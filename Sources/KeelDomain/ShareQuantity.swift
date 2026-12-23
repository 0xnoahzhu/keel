import Foundation

// Quantities of shares. IBKR counts a holding, a fill and an order of its own apps as a decimal, `10.0371`; Keel keeps that number
// as it came. An order that Keel writes has whole shares only, because the interface refuses every other one (error 10243).

extension Decimal {
    /// The whole shares in a quantity, toward zero: `10` of `10.0371`, `-10` of `-10.0371`.
    public var wholeShares: Int {
        guard !isNaN else { return 0 }
        var source = self, whole = Decimal()
        NSDecimalRound(&whole, &source, 0, self < 0 ? .up : .down)
        return Int(exactly: NSDecimalNumber(decimal: whole)) ?? 0
    }

    /// What is left of a quantity beside its whole shares, always positive: `0.0371` of `10.0371` and of `-10.0371`.
    public var shareFraction: Decimal { isNaN ? 0 : abs(self - Decimal(wholeShares)) }

    public var isWholeShares: Bool { shareFraction == 0 }
}

extension Double {
    /// The nearest number to an exact one: `10.0371` for the decimal `10.0371`, and a whole number as it is.
    public init(_ quantity: Decimal) {
        guard !quantity.isNaN else {
            self = .nan
            return
        }
        if quantity.exponent >= 0, let whole = Int(exactly: NSDecimalNumber(decimal: quantity)) {
            self.init(whole)
        } else {
            self = Double("\(quantity)") ?? NSDecimalNumber(decimal: quantity).doubleValue
        }
    }
}

extension KeelFormat {
    /// A quantity of shares or contracts as Keel writes it everywhere: up to four decimals, no zeros at the end.
    public static func quantity(_ value: Decimal?) -> String {
        value.map { exact($0, digits: 0...4) } ?? emDash
    }

    public static func quantity(_ value: Int) -> String { integer(value) }
}
