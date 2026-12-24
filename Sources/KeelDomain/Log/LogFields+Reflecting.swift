import Foundation

/// The reference of an order that Keel gives itself. Everything else in that field is a note of the person.
public enum OrderReference {
    /// `OrderReviewViewModel` marks a closing order with it.
    public static let madeByKeel: Set<String> = ["keel.close", closingStrategy]
    /// On an order of several legs that only ends what is held (A118): when it has filled, nothing else says that it did.
    public static let closingStrategy = "keel.close.strategy"

    public static func isMadeByKeel(_ reference: String) -> Bool { madeByKeel.contains(reference) }
}

extension LogFields {
    /// The fields of a value that are set, in the order in which its type names them: what is missing, empty or a plain `false` is left
    /// out. An optional `false` was said by somebody and stays. For messages and events, whose types would otherwise be written out here
    /// a second time and forgotten when they grow.
    public init(reflecting value: Any) {
        self.init()
        let mirror = Mirror(reflecting: value)
        let type = String(describing: Swift.type(of: value))
        for (label, child) in mirror.children {
            guard let label, let set = Self.value(of: child, isOptional: false) else { continue }
            append(Self.key(label, in: type, value: set), set)
        }
    }

    /// An enum whose cases carry what they are about: the name of the case and its fields.
    public static func naming(_ value: Any) -> (name: String, fields: LogFields) {
        let mirror = Mirror(reflecting: value)
        guard mirror.displayStyle == .enum, let child = mirror.children.first, let name = child.label else {
            return (String(describing: value), [:])
        }
        let payload = Mirror(reflecting: child.value)
        guard payload.displayStyle == .tuple else {
            if payload.displayStyle == .struct, !(child.value is any LogWritable) { return (name, LogFields(reflecting: child.value)) }
            return (name, Self.value(of: child.value, isOptional: false).map { ["value": $0] } ?? [:])
        }
        var fields = LogFields()
        for (label, part) in payload.children {
            guard let set = Self.value(of: part, isOptional: false) else { continue }
            fields.append(Self.key(label ?? "value", in: "", value: set), set)
        }
        return (name, fields)
    }

    private mutating func append(_ key: String, _ value: LogValue) {
        self = LogFields(all + [Field(key: key, value: value)])
    }

    /// A key says what stands under it, so that the cleaning can recognize it.
    private static func key(_ label: String, in type: String, value: LogValue) -> String {
        switch label {
        // What the person wrote beside an order.
        case "orderRef", "note": value.text.map(OrderReference.isMadeByKeel) == true ? "reference" : "orderNote"
        case "newsMessage": "bulletin"
        case "extraData": "headlineExtra"
        case "title", "text": type == "ExchangeBulletin" ? "bulletin\(label.capitalized)" : label
        case "reqId": "request"
        default: label
        }
    }

    private static func value(of any: Any, isOptional: Bool) -> LogValue? {
        let mirror = Mirror(reflecting: any)
        if mirror.displayStyle == .optional {
            guard let inside = mirror.children.first else { return nil }
            return value(of: inside.value, isOptional: true)
        }
        switch any {
        case let flag as Bool: return flag || isOptional ? .flag(flag) : nil
        case let text as String: return text.isEmpty ? nil : .text(text)
        case let bytes as Data: return bytes.isEmpty ? nil : .bytes([UInt8](bytes))
        default: break
        }
        switch mirror.displayStyle {
        case .collection, .set:
            let list = mirror.children.compactMap { value(of: $0.value, isOptional: false) }
            return list.isEmpty ? nil : .list(list)
        case .dictionary where !(any is any LogWritable):
            return mirror.children.isEmpty ? nil : .text(String(describing: any))
        default: break
        }
        if let known = any as? any LogWritable {
            let written = known.logValue
            if case .fields(let fields) = written, fields.isEmpty { return nil }
            return written
        }
        switch mirror.displayStyle {
        case .struct where !mirror.children.isEmpty:
            let fields = LogFields(reflecting: any)
            return fields.isEmpty ? nil : .fields(fields)
        case .enum:
            guard !mirror.children.isEmpty else { return .text(String(describing: any)) }
            let (name, fields) = naming(any)
            return .fields(LogFields([Field(key: name, value: fields["value"] ?? .fields(fields))]))
        case .tuple:
            return .list(mirror.children.compactMap { value(of: $0.value, isOptional: false) })
        default:
            return .text(String(describing: any))
        }
    }
}
