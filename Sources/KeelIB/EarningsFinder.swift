import Foundation

/// Finds the day of the next earnings of one stock by halving the time ahead (`A92`). IBKR names no dates: its scanner only says which
/// stocks have earnings between two moments, at most 50 of them and the earliest first. A band around the price keeps the others out.
struct EarningsFinder: Sendable {
    enum Answer: Sendable {
        /// The stock is among the rows.
        case named
        /// It is not, and the rows are all there are.
        case absent
        /// It is not, but there were more rows than IBKR sends.
        case cutOff
    }

    enum Failure: Error { case undecided }

    /// How many days ahead are searched.
    static let horizon = 120
    /// The first width of the band, as a part of the price, and the narrower ones for a crowded band.
    static let widths = [0.03, 0.01, 0.003]
    /// The price moves, and the scanner may have an older one.
    static let widest = 0.10
    /// More questions than this are not worth one date.
    static let mostScans = 24

    /// Asks for the days `range`, counted from today, and a band of `width` around the price.
    let scan: @Sendable (_ range: Range<Int>, _ width: Double) async throws -> Answer

    private(set) var scans = 0
    private var width = EarningsFinder.widths[0]

    init(scan: @escaping @Sendable (_ range: Range<Int>, _ width: Double) async throws -> Answer) { self.scan = scan }

    /// The day, counted from today, or `nil` when the scan does not name the stock. An answer that contradicts itself throws.
    mutating func day() async throws -> Int? {
        let all = 0..<Self.horizon
        var isNamed = false
        search: for candidate in Self.widths {
            let wider = width
            width = candidate
            switch try await ask(all) {
            case .named:
                isNamed = true
                break search
            case .absent:
                guard candidate == Self.widths[0] else {
                    // The stock may stand between the two bands, where too many others hid it: there the halves are looked at.
                    width = wider
                    break search
                }
                width = Self.widest
                let wide = try await ask(all)
                if case .absent = wide { return nil }
                if case .named = wide { isNamed = true }
                break search
            case .cutOff: continue
            }
        }
        return try await narrow(all, isNamed: isNamed, wasSeen: isNamed)
    }

    private mutating func ask(_ range: Range<Int>) async throws -> Answer {
        guard scans < Self.mostScans else { throw Failure.undecided }
        try Task.checkCancellation()
        scans += 1
        return try await scan(range, width)
    }

    /// `isNamed`: the day is known to be in this range. `wasSeen`: a scan of just this range has named the stock.
    private mutating func narrow(_ range: Range<Int>, isNamed: Bool, wasSeen: Bool) async throws -> Int? {
        if range.count == 1 {
            if wasSeen { return range.lowerBound }
            // It was found by leaving the others out: the stock may have left the band meanwhile.
            if case .named = try await ask(range) { return range.lowerBound }
            if isNamed { throw Failure.undecided }
            return nil
        }
        let middle = range.lowerBound + range.count / 2
        let (early, late) = (range.lowerBound..<middle, middle..<range.upperBound)
        switch try await ask(early) {
        case .named: return try await narrow(early, isNamed: true, wasSeen: true)
        case .absent: break
        case .cutOff: if let day = try await narrow(early, isNamed: false, wasSeen: false) { return day }
        }
        if isNamed { return try await narrow(late, isNamed: true, wasSeen: false) }
        switch try await ask(late) {
        case .named: return try await narrow(late, isNamed: true, wasSeen: true)
        case .absent: return nil
        case .cutOff: return try await narrow(late, isNamed: false, wasSeen: false)
        }
    }
}
