import Foundation

/// One value of a message, as the mock gateway holds it: by meaning, not by number or byte.
public enum WireValue: Sendable, Hashable {
    case integer(Int64)
    case flag(Bool)
    case real(Double)
    case text(String)
    case group(WireMessage)
    case many([WireValue])
    case pairs([String: String])
}

/// What can stand in a `WireMessage` literal.
public protocol WireValueSource: Sendable {
    var wireValue: WireValue { get }
}

extension Int: WireValueSource { public var wireValue: WireValue { .integer(Int64(self)) } }
extension Int64: WireValueSource { public var wireValue: WireValue { .integer(self) } }
extension Bool: WireValueSource { public var wireValue: WireValue { .flag(self) } }
extension Double: WireValueSource { public var wireValue: WireValue { .real(self) } }
extension String: WireValueSource { public var wireValue: WireValue { .text(self) } }
/// Quantities travel as decimal text, so that fractions of a share keep every digit.
extension Decimal: WireValueSource { public var wireValue: WireValue { .text(WireNumber.text(self)) } }
extension WireValue: WireValueSource { public var wireValue: WireValue { self } }
extension Array: WireValueSource where Element: WireValueSource {
    public var wireValue: WireValue { .many(map(\.wireValue)) }
}
extension Dictionary: WireValueSource where Key == String, Value == String {
    public var wireValue: WireValue { .pairs(self) }
}

/// A message of the wire protocol by name, with its fields by name.
///
/// This is the mock gateway's own picture of a message. It knows nothing of the client's message types: which number, type and
/// place a field has on the wire is decided by the mock's own `WireDictionary`, so that a wrong number on either side shows as
/// a difference between the two.
public struct WireMessage: Sendable, Hashable, WireValueSource, CustomStringConvertible {
    public let name: String
    public private(set) var fields: [String: WireValue]

    public init(_ name: String, _ fields: KeyValuePairs<String, (any WireValueSource)?> = [:]) {
        self.name = name
        self.fields = [:]
        for (field, value) in fields {
            if let value { self.fields[field] = value.wireValue }
        }
    }

    public var wireValue: WireValue { .group(self) }

    public subscript(field: String) -> WireValue? {
        get { fields[field] }
        set { fields[field] = newValue }
    }

    /// Sets a field, or takes it out of the message when `value` is `nil`: "not sent" and "sent as zero" are different things.
    public mutating func set(_ field: String, _ value: (any WireValueSource)?) {
        fields[field] = value?.wireValue
    }

    public func setting(_ field: String, _ value: (any WireValueSource)?) -> WireMessage {
        var copy = self
        copy.set(field, value)
        return copy
    }

    public func has(_ field: String) -> Bool { fields[field] != nil }

    public func integer(_ field: String) -> Int? {
        switch fields[field] {
        case .integer(let value): return Int(value)
        case .flag(let value): return value ? 1 : 0
        case .text(let value): return Int(value)
        default: return nil
        }
    }

    public func flag(_ field: String) -> Bool {
        (integer(field) ?? 0) != 0
    }

    public func real(_ field: String) -> Double? {
        switch fields[field] {
        case .real(let value): return value
        case .integer(let value): return Double(value)
        case .text(let value): return Double(value)
        default: return nil
        }
    }

    public func text(_ field: String) -> String {
        switch fields[field] {
        case .text(let value): return value
        case .integer(let value): return String(value)
        case .real(let value): return WireNumber.text(value)
        default: return ""
        }
    }

    public func quantity(_ field: String) -> Decimal? {
        switch fields[field] {
        case .text(let value): return Decimal(string: value, locale: Locale(identifier: "en_US_POSIX"))
        case .integer(let value): return Decimal(value)
        case .real(let value): return Decimal(string: WireNumber.text(value), locale: Locale(identifier: "en_US_POSIX"))
        default: return nil
        }
    }

    public func group(_ field: String) -> WireMessage? {
        if case .group(let message) = fields[field] { return message }
        return nil
    }

    public func groups(_ field: String) -> [WireMessage] {
        guard case .many(let values) = fields[field] else { return [] }
        return values.compactMap { value in
            if case .group(let message) = value { return message }
            return nil
        }
    }

    public func texts(_ field: String) -> [String] {
        guard case .many(let values) = fields[field] else { return [] }
        return values.compactMap { value in
            if case .text(let text) = value { return text }
            return nil
        }
    }

    public func pairs(_ field: String) -> [String: String] {
        if case .pairs(let pairs) = fields[field] { return pairs }
        return [:]
    }

    public var description: String {
        let body = fields.keys.sorted().map { key in "\(key): \(fields[key].map(String.init(describing:)) ?? "")" }
        return "\(name)(\(body.joined(separator: ", ")))"
    }
}

extension WireValue: CustomStringConvertible {
    public var description: String {
        switch self {
        case .integer(let value): return String(value)
        case .flag(let value): return value ? "true" : "false"
        case .real(let value): return WireNumber.text(value)
        case .text(let value): return "\"\(value)\""
        case .group(let value): return value.description
        case .many(let values): return "[\(values.map(\.description).joined(separator: ", "))]"
        case .pairs(let pairs): return pairs.keys.sorted().map { "\($0)=\(pairs[$0] ?? "")" }.joined(separator: ",")
        }
    }
}

/// How the Gateway writes numbers as text.
public enum WireNumber {
    /// The largest double: IB's mark for "no value" in a field that is always sent.
    public static let unset = Double.greatestFiniteMagnitude

    /// The shortest text that reads back as the same double; whole numbers without a fraction (`184`, `0.5`, `1.7976931348623157E308`).
    public static func text(_ value: Double) -> String {
        if value == unset { return "1.7976931348623157E308" }
        if value.isFinite, value == value.rounded(), abs(value) < 1e15 { return String(Int64(value)) }
        return String(value)
    }

    public static func text(_ value: Decimal) -> String {
        var copy = value
        return NSDecimalString(&copy, Locale(identifier: "en_US_POSIX"))
    }

    /// Money and prices with two decimals, as account values come (`248840.30`).
    public static func money(_ value: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), value)
    }

    /// Rounded to `places` decimals, without the noise of binary fractions.
    public static func rounded(_ value: Double, _ places: Int = 2) -> Double {
        let scale = pow(10, Double(places))
        return (value * scale).rounded() / scale
    }
}
