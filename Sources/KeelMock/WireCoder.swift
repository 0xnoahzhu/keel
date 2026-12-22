import Foundation

/// The mock gateway's own reading and writing of bytes, driven by `WireDictionary`.
///
/// Nothing here calls into `KeelWire`. A request the client writes must read cleanly here, field by field; whatever does not
/// (an unknown field number, another type, a field sent twice, bytes left over) becomes a fault that a test can ask for.
enum WireCoder {
    /// Added to a message's number when its body is Protobuf.
    static let binaryOffset = 200
    /// From here on the message number is four bytes instead of text.
    static let binaryNumberFrom = 201
    static let longestPayload = 0xFF_FFFF

    // MARK: - Writing

    /// Length and payload.
    static func frame(_ payload: [UInt8]) -> [UInt8] {
        fourBytes(payload.count) + payload
    }

    static func fourBytes(_ value: Int) -> [UInt8] {
        let bits = UInt32(truncatingIfNeeded: value)
        return [UInt8(truncatingIfNeeded: bits >> 24), UInt8(truncatingIfNeeded: bits >> 16),
                UInt8(truncatingIfNeeded: bits >> 8), UInt8(truncatingIfNeeded: bits)]
    }

    /// The payload of `message` in the form a Gateway of `serverVersion` uses for it, or `nil` with a fault.
    static func payload(_ message: WireMessage, serverVersion: Int, faults: inout [String]) -> [UInt8]? {
        guard let layout = WireDictionary.layouts[message.name], layout.direction != .part else {
            faults.append("There is no message \(message.name)")
            return nil
        }
        if serverVersion >= layout.binaryFrom {
            return fourBytes(layout.id + binaryOffset) + binary(message, layout, &faults)
        }
        guard let places = WireDictionary.textForms[message.name] else {
            faults.append("\(message.name) has no text form in the mock gateway (server version \(serverVersion))")
            return nil
        }
        var words: [String] = []
        write(places, of: message, layout, into: &words, &faults)
        let head = serverVersion >= binaryNumberFrom ? fourBytes(layout.id) : Array("\(layout.id)\0".utf8)
        return words.reduce(into: head) { bytes, word in
            bytes.append(contentsOf: word.utf8)
            bytes.append(0)
        }
    }

    private static func binary(
        _ message: WireMessage, _ layout: WireDictionary.Layout, _ faults: inout [String]
    ) -> [UInt8] {
        for name in message.fields.keys.sorted() where layout.byName[name] == nil {
            faults.append("\(message.name) has no field \(name)")
        }
        var bytes: [UInt8] = []
        for number in layout.byNumber.keys.sorted() {
            guard let field = layout.byNumber[number], let value = message[field.name] else { continue }
            if field.isRepeated {
                guard case .many(let values) = value else {
                    faults.append("\(message.name).\(field.name) is a list")
                    continue
                }
                append(values, as: field, in: message.name, to: &bytes, &faults)
            } else {
                append(value, as: field, in: message.name, to: &bytes, &faults)
            }
        }
        return bytes
    }

    private static func append(
        _ values: [WireValue], as field: WireDictionary.Field, in owner: String, to bytes: inout [UInt8], _ faults: inout [String]
    ) {
        switch field.kind {
        case .text, .pairs, .group:
            for value in values { append(value, as: field, in: owner, to: &bytes, &faults) }
        case .int32, .int64, .flag, .real:
            // Lists of numbers travel packed: one block with all values behind each other.
            guard !values.isEmpty else { return }
            var block: [UInt8] = []
            for value in values {
                guard let raw = scalar(value, field.kind) else {
                    faults.append("\(owner).\(field.name) cannot hold \(value)")
                    continue
                }
                block.append(contentsOf: raw)
            }
            append(block: block, number: field.number, to: &bytes)
        }
    }

    private static func append(
        _ value: WireValue, as field: WireDictionary.Field, in owner: String, to bytes: inout [UInt8], _ faults: inout [String]
    ) {
        switch (field.kind, value) {
        case (.text, .text(let text)):
            append(block: Array(text.utf8), number: field.number, to: &bytes)
        case (.text, .real), (.text, .integer):
            append(block: Array(value.description.utf8), number: field.number, to: &bytes)
        case (.pairs, .pairs(let pairs)):
            for key in pairs.keys.sorted() {
                var entry: [UInt8] = []
                append(block: Array(key.utf8), number: 1, to: &entry)
                append(block: Array((pairs[key] ?? "").utf8), number: 2, to: &entry)
                append(block: entry, number: field.number, to: &bytes)
            }
        case (.group(let part), .group(let message)):
            guard part == message.name, let layout = WireDictionary.layouts[part] else {
                faults.append("\(owner).\(field.name) holds a \(part), not a \(message.name)")
                return
            }
            append(block: binary(message, layout, &faults), number: field.number, to: &bytes)
        default:
            guard let raw = scalar(value, field.kind) else {
                faults.append("\(owner).\(field.name) cannot hold \(value)")
                return
            }
            append(varint: UInt64(field.number) << 3 | (field.kind == .real ? 1 : 0), to: &bytes)
            bytes.append(contentsOf: raw)
        }
    }

    private static func scalar(_ value: WireValue, _ kind: WireDictionary.Kind) -> [UInt8]? {
        var bytes: [UInt8] = []
        switch (kind, value) {
        case (.int32, .integer(let number)):
            guard Int32(exactly: number) != nil else { return nil }
            append(varint: UInt64(bitPattern: number), to: &bytes)
        case (.int64, .integer(let number)):
            append(varint: UInt64(bitPattern: number), to: &bytes)
        case (.flag, .flag(let flag)):
            bytes.append(flag ? 1 : 0)
        case (.real, .real(let number)):
            withUnsafeBytes(of: number.bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
        case (.real, .integer(let number)):
            withUnsafeBytes(of: Double(number).bitPattern.littleEndian) { bytes.append(contentsOf: $0) }
        default:
            return nil
        }
        return bytes
    }

    private static func append(block: [UInt8], number: Int, to bytes: inout [UInt8]) {
        append(varint: UInt64(number) << 3 | 2, to: &bytes)
        append(varint: UInt64(block.count), to: &bytes)
        bytes.append(contentsOf: block)
    }

    private static func append(varint value: UInt64, to bytes: inout [UInt8]) {
        var rest = value
        while rest > 0x7F {
            bytes.append(UInt8(truncatingIfNeeded: rest) | 0x80)
            rest >>= 7
        }
        bytes.append(UInt8(rest))
    }

    private static func write(
        _ places: [WireDictionary.Place], of message: WireMessage, _ layout: WireDictionary.Layout,
        into words: inout [String], _ faults: inout [String]
    ) {
        for place in places {
            switch place {
            case .constant(let text):
                words.append(text)
            case .blank:
                words.append("")
            case .legs:
                guard message.group("contract")?.text("secType") == "BAG" else { continue }
                let legs = message.group("contract")?.groups("comboLegs") ?? []
                words.append(String(legs.count))
                for leg in legs { words += [leg.text("conId"), leg.text("ratio"), leg.text("action"), leg.text("exchange")] }
            case .field(let path):
                let kind = WireDictionary.kind(of: path, in: layout)?.kind
                words.append(word(message.value(at: path), kind))
            case .values(let name):
                let values: [WireValue] = if case .many(let list) = message[name] { list } else { [] }
                words.append(String(values.count))
                words.append(contentsOf: values.map { word($0, nil) })
            case .groups(let path, let inner):
                let values: [WireValue] = if case .many(let list) = message.value(at: path) { list } else { [] }
                words.append(String(values.count))
                for case .group(let part) in values {
                    guard let partLayout = WireDictionary.layouts[part.name] else { continue }
                    write(inner, of: part, partLayout, into: &words, &faults)
                }
            }
        }
    }

    /// Text beyond ASCII is escaped in the text form.
    private static func word(_ value: WireValue?, _ kind: WireDictionary.Kind?) -> String {
        switch value {
        case .none: return kind == .int32 || kind == .int64 || kind == .flag ? "0" : ""
        case .flag(let flag): return flag ? "1" : "0"
        case .text(let text):
            guard text.contains(where: { !$0.isASCII }) else { return text }
            return text.utf16.map { $0 < 0x80 ? String(UnicodeScalar(UInt8($0))) : String(format: "\\u%04x", $0) }.joined()
        case .some(let value): return value.description
        }
    }

    // MARK: - Reading

    /// Reads the payload of a request. `nil` when it is none that the dictionary knows; what is wrong with it goes to `faults`.
    static func request(_ payload: [UInt8], serverVersion: Int, faults: inout [String]) -> WireMessage? {
        let number: Int
        let body: ArraySlice<UInt8>
        if serverVersion >= binaryNumberFrom {
            guard payload.count >= 4 else {
                faults.append("A request of \(payload.count) bytes has no message number")
                return nil
            }
            number = payload.prefix(4).reduce(0) { $0 << 8 | Int($1) }
            body = payload.dropFirst(4)
        } else {
            guard let end = payload.firstIndex(of: 0),
                  let head = Int(String(decoding: payload[..<end], as: UTF8.self)) else {
                faults.append("A request does not begin with a message number in text")
                return nil
            }
            number = head
            body = payload[(end + 1)...]
        }
        let isBinary = number > binaryOffset
        let id = isBinary ? number - binaryOffset : number
        guard let name = WireDictionary.requestNames[id], let layout = WireDictionary.layouts[name] else {
            faults.append("There is no request with the number \(number)")
            return nil
        }
        guard isBinary == (serverVersion >= layout.binaryFrom) else {
            faults.append("\(name) came as \(isBinary ? "Protobuf" : "text") at server version \(serverVersion)")
            return nil
        }
        if isBinary { return message(name, layout, body, &faults) }
        guard let places = WireDictionary.textForms[name] else {
            faults.append("\(name) has no text form in the mock gateway (server version \(serverVersion))")
            return nil
        }
        guard body.isEmpty || body.last == 0 else {
            faults.append("\(name) does not end with a separator")
            return nil
        }
        var words = body.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }[...]
        words = words.dropLast()
        var message = WireMessage(name)
        read(places, into: &message, layout, from: &words, &faults)
        if !words.isEmpty { faults.append("\(name) has \(words.count) fields too many: \(words.joined(separator: "|"))") }
        return message
    }

    private static func message(
        _ name: String, _ layout: WireDictionary.Layout, _ bytes: ArraySlice<UInt8>, _ faults: inout [String]
    ) -> WireMessage {
        var message = WireMessage(name)
        var rest = bytes
        while !rest.isEmpty {
            guard let key = varint(&rest) else {
                faults.append("\(name) ends in the middle of a field number")
                return message
            }
            let number = Int(key >> 3)
            let wire = Int(key & 7)
            guard let raw = rawValue(wire, &rest) else {
                faults.append("\(name) ends in the middle of field \(number)")
                return message
            }
            guard let field = layout.byNumber[number] else {
                faults.append("\(name) has an unknown field \(number)")
                continue
            }
            guard let values = values(raw, field, owner: name, &faults) else {
                faults.append("\(name).\(field.name) has the wire type \(wire)")
                continue
            }
            if field.isRepeated {
                let before: [WireValue] = if case .many(let list) = message[field.name] { list } else { [] }
                message[field.name] = .many(before + values)
            } else if field.kind == .pairs {
                var pairs = message.pairs(field.name)
                for case .pairs(let more) in values { pairs.merge(more) { _, new in new } }
                message[field.name] = .pairs(pairs)
            } else {
                if message.has(field.name) { faults.append("\(name).\(field.name) was sent twice") }
                message[field.name] = values.last
            }
        }
        return message
    }

    private enum Raw {
        case number(UInt64)
        case eight(UInt64)
        case block(ArraySlice<UInt8>)
    }

    private static func rawValue(_ wire: Int, _ rest: inout ArraySlice<UInt8>) -> Raw? {
        switch wire {
        case 0:
            return varint(&rest).map(Raw.number)
        case 1:
            return eightBytes(&rest).map(Raw.eight)
        case 2:
            guard let count = varint(&rest).flatMap({ Int(exactly: $0) }), count <= rest.count else { return nil }
            defer { rest = rest.dropFirst(count) }
            return .block(rest.prefix(count))
        default:
            return nil
        }
    }

    private static func values(
        _ raw: Raw, _ field: WireDictionary.Field, owner: String, _ faults: inout [String]
    ) -> [WireValue]? {
        switch (field.kind, raw) {
        case (.int32, .number(let bits)), (.int64, .number(let bits)):
            let number = Int64(bitPattern: bits)
            if field.kind == .int32, Int32(exactly: number) == nil {
                faults.append("\(owner).\(field.name) does not fit in 32 bits: \(number)")
            }
            return [.integer(number)]
        case (.flag, .number(let bits)):
            if bits > 1 { faults.append("\(owner).\(field.name) is a flag with the value \(bits)") }
            return [.flag(bits != 0)]
        case (.real, .eight(let bits)):
            return [.real(Double(bitPattern: bits))]
        case (.text, .block(let bytes)):
            guard let text = String(validating: bytes, as: UTF8.self) else {
                faults.append("\(owner).\(field.name) is not UTF-8")
                return []
            }
            return [.text(text)]
        case (.group(let part), .block(let bytes)):
            guard let layout = WireDictionary.layouts[part] else { return nil }
            return [.group(message(part, layout, bytes, &faults))]
        case (.pairs, .block(let bytes)):
            return pair(bytes).map { [.pairs($0)] }
        case (.int32, .block(let bytes)), (.int64, .block(let bytes)), (.flag, .block(let bytes)), (.real, .block(let bytes)):
            guard field.isRepeated else { return nil }
            return unpacked(bytes, field, owner: owner, &faults)
        default:
            return nil
        }
    }

    private static func unpacked(
        _ bytes: ArraySlice<UInt8>, _ field: WireDictionary.Field, owner: String, _ faults: inout [String]
    ) -> [WireValue]? {
        var rest = bytes
        var result: [WireValue] = []
        while !rest.isEmpty {
            guard let raw = rawValue(field.kind == .real ? 1 : 0, &rest) else { return nil }
            result.append(contentsOf: values(raw, field, owner: owner, &faults) ?? [])
        }
        return result
    }

    private static func pair(_ bytes: ArraySlice<UInt8>) -> [String: String]? {
        var rest = bytes
        var key = ""
        var value = ""
        while !rest.isEmpty {
            guard let head = varint(&rest), case .block(let block)? = rawValue(Int(head & 7), &rest),
                  let text = String(validating: block, as: UTF8.self) else { return nil }
            switch head >> 3 {
            case 1: key = text
            case 2: value = text
            default: return nil
            }
        }
        return [key: value]
    }

    private static func varint(_ rest: inout ArraySlice<UInt8>) -> UInt64? {
        var value: UInt64 = 0
        for shift in stride(from: UInt64(0), through: 63, by: 7) {
            guard let byte = rest.popFirst() else { return nil }
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
        }
        return nil
    }

    private static func eightBytes(_ rest: inout ArraySlice<UInt8>) -> UInt64? {
        guard rest.count >= 8 else { return nil }
        let value = rest.prefix(8).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        rest = rest.dropFirst(8)
        return value
    }

    private static func read(
        _ places: [WireDictionary.Place], into message: inout WireMessage, _ layout: WireDictionary.Layout,
        from words: inout ArraySlice<String>, _ faults: inout [String]
    ) {
        for place in places {
            switch place {
            case .constant(let expected):
                guard let word = words.popFirst() else { return tooShort(message, &faults) }
                if word != expected { faults.append("\(message.name) has \(word) where \(expected) belongs") }
            case .blank:
                guard words.popFirst() != nil else { return tooShort(message, &faults) }
            case .field(let path):
                guard let word = words.popFirst() else { return tooShort(message, &faults) }
                guard !word.isEmpty, let field = WireDictionary.kind(of: path, in: layout) else { continue }
                guard let value = value(of: word, field.kind) else {
                    faults.append("\(message.name).\(path) cannot be \(word)")
                    continue
                }
                message.set(value, at: path)
            case .legs:
                guard message.group("contract")?.text("secType") == "BAG" else { continue }
                guard let count = words.popFirst().flatMap({ Int($0) }), words.count >= count * 4 else {
                    return tooShort(message, &faults)
                }
                var legs: [WireMessage] = []
                for _ in 0..<count {
                    let four = Array(words.prefix(4))
                    words = words.dropFirst(4)
                    legs.append(WireMessage("ComboLeg", [
                        "conId": Int(four[0]), "ratio": Int(four[1]), "action": four[2], "exchange": four[3]
                    ]))
                }
                message.set(legs.wireValue, at: "contract.comboLegs")
            case .values, .groups:
                faults.append("\(message.name): lists are not read in the text form")
                return
            }
        }
    }

    private static func tooShort(_ message: WireMessage, _ faults: inout [String]) {
        faults.append("\(message.name) has too few fields")
    }

    private static func value(of word: String, _ kind: WireDictionary.Kind) -> WireValue? {
        switch kind {
        case .int32, .int64: return Int64(word).map(WireValue.integer)
        case .flag: return word == "1" ? .flag(true) : (word == "0" ? .flag(false) : nil)
        case .real: return Double(word).map(WireValue.real)
        case .text: return .text(word)
        case .pairs, .group: return nil
        }
    }
}

extension WireMessage {
    /// The value at a path such as `contract.conId`.
    func value(at path: String) -> WireValue? {
        let steps = path.split(separator: ".", maxSplits: 1).map(String.init)
        guard let first = steps.first else { return nil }
        guard steps.count == 2 else { return self[first] }
        return group(first)?.value(at: steps[1])
    }

    mutating func set(_ value: WireValue, at path: String) {
        let steps = path.split(separator: ".", maxSplits: 1).map(String.init)
        guard let first = steps.first else { return }
        guard steps.count == 2 else {
            self[first] = value
            return
        }
        guard case .group(let part)? = WireDictionary.layouts[name]?.byName[first]?.kind else { return }
        var inner = group(first) ?? WireMessage(part)
        inner.set(value, at: steps[1])
        self[first] = .group(inner)
    }
}

/// Cuts the client's byte stream into its greeting and its frames, however the bytes are sliced on the way.
struct WireInbox {
    enum Item: Equatable {
        /// The client's first words: the versions it speaks.
        case greeting(lowest: Int, highest: Int)
        case payload([UInt8])
        /// The stream cannot be read any further.
        case broken(String)
    }

    private var bytes: ArraySlice<UInt8> = []
    private var hasGreeted = false
    private var isBroken = false

    mutating func append(_ data: Data) {
        bytes.append(contentsOf: data)
    }

    mutating func next() -> Item? {
        guard !isBroken else { return nil }
        guard hasGreeted else { return greeting() }
        guard bytes.count >= 4 else { return nil }
        let length = bytes.prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard (1...WireCoder.longestPayload).contains(length) else { return broken("A frame of \(length) bytes") }
        guard bytes.count >= 4 + length else { return nil }
        defer { drop(4 + length) }
        return .payload(Array(bytes.dropFirst(4).prefix(length)))
    }

    private mutating func greeting() -> Item? {
        let mark = Array("API\0".utf8)
        guard bytes.prefix(4).elementsEqual(mark.prefix(min(4, bytes.count))) else { return broken("The greeting does not begin with API") }
        guard bytes.count >= 8 else { return nil }
        let length = bytes.dropFirst(4).prefix(4).reduce(0) { $0 << 8 | Int($1) }
        guard (1...1_000).contains(length) else { return broken("A greeting of \(length) bytes") }
        guard bytes.count >= 8 + length else { return nil }
        let text = String(decoding: bytes.dropFirst(8).prefix(length), as: UTF8.self)
        drop(8 + length)
        let versions = text.prefix { $0 != " " }
        guard versions.hasPrefix("v") else { return broken("The greeting has no versions: \(text)") }
        let ends = versions.dropFirst().components(separatedBy: "..").compactMap { Int($0) }
        guard let lowest = ends.first, let highest = ends.last, ends.count <= 2, lowest <= highest else {
            return broken("The greeting has no versions: \(text)")
        }
        hasGreeted = true
        return .greeting(lowest: lowest, highest: highest)
    }

    private mutating func drop(_ count: Int) {
        bytes = ArraySlice(bytes.dropFirst(count))
    }

    private mutating func broken(_ reason: String) -> Item {
        isBroken = true
        return .broken(reason)
    }
}
