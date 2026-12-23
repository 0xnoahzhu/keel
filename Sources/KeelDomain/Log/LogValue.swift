import Foundation

/// One value in a line of the log. What it may contain is decided by the writer, in one place: see `docs/dev/LOG.md`.
public enum LogValue: Sendable, Hashable {
    case text(String)
    case integer(Int)
    case number(Double)
    case flag(Bool)
    /// Written in the time of New York, as the line itself.
    case time(Date)
    case list([LogValue])
    case fields(LogFields)
    /// Bytes nobody could read, for example the beginning of a message that cannot be decoded.
    case bytes([UInt8])

    public var text: String? {
        if case .text(let text) = self { text } else { nil }
    }

    public var integer: Int? {
        if case .integer(let integer) = self { integer } else { nil }
    }

    /// A whole number counts too: a file does not tell `184` from `184.0`.
    public var number: Double? {
        switch self {
        case .number(let number): number
        case .integer(let integer): Double(integer)
        default: nil
        }
    }

    public var flag: Bool? {
        if case .flag(let flag) = self { flag } else { nil }
    }

    public var list: [LogValue]? {
        if case .list(let list) = self { list } else { nil }
    }

    public var fields: LogFields? {
        if case .fields(let fields) = self { fields } else { nil }
    }

    /// The value as one would compare it: an order number is a text in one place and a number in another.
    public var plain: String? {
        switch self {
        case .text(let text): text
        case .integer(let integer): String(integer)
        case .number(let number): String(number)
        case .flag(let flag): String(flag)
        default: nil
        }
    }
}

/// The fields of a line, in the order in which they were given. A field without a value is left out:
///
///     ["order": 17, "symbol": contract.symbol, "limit": order.limitPrice, "side": order.side]
public struct LogFields: Sendable, Hashable, ExpressibleByDictionaryLiteral, Sequence {
    public struct Field: Sendable, Hashable {
        public let key: String
        public let value: LogValue

        public init(key: String, value: LogValue) {
            self.key = key
            self.value = value
        }
    }

    public private(set) var all: [Field]

    public init(_ all: [Field] = []) {
        self.all = all
    }

    public init(dictionaryLiteral elements: (String, (any LogWritable)?)...) {
        all = []
        all.reserveCapacity(elements.count)
        for (key, value) in elements {
            if let value { all.append(Field(key: key, value: value.logValue)) }
        }
    }

    /// What a line about a contract says of it: the symbol, and for an option the contract too.
    public init(contract: Contract) {
        all = [Field(key: "symbol", value: .text(contract.symbol))]
        if contract.option != nil { all.append(Field(key: "contract", value: .text(contract.id))) }
    }

    public var isEmpty: Bool { all.isEmpty }
    public var count: Int { all.count }

    public func makeIterator() -> IndexingIterator<[Field]> { all.makeIterator() }

    public subscript(key: String) -> LogValue? {
        get { all.first { $0.key == key }?.value }
        set {
            let index = all.firstIndex { $0.key == key }
            switch (index, newValue) {
            case (let index?, let value?): all[index] = Field(key: key, value: value)
            case (let index?, nil): all.remove(at: index)
            case (nil, let value?): all.append(Field(key: key, value: value))
            case (nil, nil): break
            }
        }
    }

    /// The fields of both; where both have a field, that of `other` counts.
    public func with(_ other: LogFields) -> LogFields {
        var result = self
        for field in other { result[field.key] = field.value }
        return result
    }
}

/// What can stand in a field. An enum whose raw value is a text needs only the name of the protocol.
public protocol LogWritable {
    var logValue: LogValue { get }
}

extension LogWritable where Self: RawRepresentable, RawValue == String {
    public var logValue: LogValue { .text(rawValue) }
}

extension LogValue: LogWritable {
    public var logValue: LogValue { self }
}

extension LogFields: LogWritable {
    public var logValue: LogValue { .fields(self) }
}

extension String: LogWritable {
    public var logValue: LogValue { .text(self) }
}

extension Substring: LogWritable {
    public var logValue: LogValue { .text(String(self)) }
}

extension Bool: LogWritable {
    public var logValue: LogValue { .flag(self) }
}

extension Int: LogWritable {
    public var logValue: LogValue { .integer(self) }
}

extension Int32: LogWritable {
    public var logValue: LogValue { .integer(Int(self)) }
}

extension Int64: LogWritable {
    public var logValue: LogValue { .integer(Int(self)) }
}

extension UInt64: LogWritable {
    public var logValue: LogValue { Int(exactly: self).map(LogValue.integer) ?? .text(String(self)) }
}

extension Double: LogWritable {
    public var logValue: LogValue { .number(self) }
}

extension Decimal: LogWritable {
    public var logValue: LogValue { .number(NSDecimalNumber(decimal: self).doubleValue) }
}

extension Date: LogWritable {
    public var logValue: LogValue { .time(self) }
}

/// In seconds, to the microsecond.
extension Duration: LogWritable {
    public var logValue: LogValue {
        let (seconds, attoseconds) = components
        return .number(Double(seconds) + Double(attoseconds / 1_000_000_000_000) / 1_000_000)
    }
}

extension Array: LogWritable where Element: LogWritable {
    public var logValue: LogValue { .list(map(\.logValue)) }
}

/// By the alphabet. Values of several types need the type to be named: `["type": 1, "text": "x"] as LogFields`.
extension Dictionary: LogWritable where Key == String, Value: LogWritable {
    public var logValue: LogValue {
        .fields(LogFields(sorted { $0.key < $1.key }.map { .init(key: $0.key, value: $0.value.logValue) }))
    }
}

/// As it is, so that the writer knows which account it is and gives it its invented number. `masked` would stay in the file with four
/// digits of the real one.
extension AccountNumber: LogWritable {
    public var logValue: LogValue { .text(text) }
}

extension Contract: LogWritable {
    public var logValue: LogValue { .text(id) }
}

extension TradeDate: LogWritable {
    public var logValue: LogValue { .text(description) }
}

extension AssetKind: LogWritable {}
extension OptionRight: LogWritable {}
extension OrderSide: LogWritable {}
extension TimeInForce: LogWritable {}
extension IBOrderStatus: LogWritable {}
extension BarInterval: LogWritable {}
extension AccountMode: LogWritable {}
