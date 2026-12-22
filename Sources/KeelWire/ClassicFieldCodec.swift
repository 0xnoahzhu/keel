import Foundation

/// Sentinel values and normalization helpers shared by classic NUL-delimited and Protobuf IB wire messages.
public enum IBWireSentinels {
    /// Sentinel request/order ID (`-1`) used for connection-level errors and notices.
    public static let noValidId: Int32 = -1

    /// Classic & wire sentinel for an unset 32-bit integer (`2,147,483,647`).
    public static let unsetInt32: Int32 = .max

    /// Classic & wire sentinel for an unset 64-bit integer (`9,223,372,036,854,775,807`).
    public static let unsetInt64: Int64 = .max

    /// Classic & wire sentinel for an unset IEEE-754 double (`1.7976931348623157e+308`).
    public static let unsetDouble: Double = .greatestFiniteMagnitude

    /// Lower bound near `Double.greatestFiniteMagnitude` catching decimal formatting round-off of `DBL_MAX`.
    private static let unsetDoubleThreshold: Double = 1.797693134862315e+308

    /// Wire string representation of `+Infinity` in classic IB fields.
    public static let infinityString = "Infinity"

    /// IB `UNSET_DECIMAL` (`2^127 - 1`) string representation, alongside integer/double max sentinel strings.
    public static let unsetDecimalString = "170141183460469231731687303715884105727"

    private static let posixLocale = Locale(identifier: "en_US_POSIX")

    private static let invalidDecimalTokens: Set<String> = [
        "",
        "2147483647",
        "9223372036854775807",
        "-9223372036854775808",
        "170141183460469231731687303715884105727",
        "1.7976931348623157E308",
        "1.7976931348623157e308",
        "1.7976931348623157E+308",
        "1.7976931348623157e+308",
        "NaN",
        "nan",
        "Infinity",
        "-Infinity",
        "inf",
        "-inf"
    ]

    /// Maps `Int32.max` (`UNSET_INTEGER`) to `nil`.
    public static func normalizeOptionalInt32(_ value: Int32?) -> Int32? {
        guard let value, value != unsetInt32 else { return nil }
        return value
    }

    /// Maps `Int(Int32.max)` and `Int.max` to `nil`.
    public static func normalizeOptionalInt(_ value: Int?) -> Int? {
        guard let value, value != Int(unsetInt32), value != Int.max else { return nil }
        return value
    }

    /// Maps `Int64.max` (`UNSET_LONG`) to `nil`.
    public static func normalizeOptionalInt64(_ value: Int64?) -> Int64? {
        guard let value, value != unsetInt64 else { return nil }
        return value
    }

    /// Maps `DBL_MAX`, `NaN`, and `±Infinity` to `nil`.
    public static func normalizeOptionalDouble(_ value: Double?) -> Double? {
        guard let value, value.isFinite, abs(value) < unsetDoubleThreshold else {
            return nil
        }
        return value
    }

    /// Maps IB option-computation greek sentinels (`-1`, `-2`, `DBL_MAX`, non-finite) to `nil` (`IB-INTERFACES.md` §2.5, §4.5 #34).
    /// Valid negative greeks such as `-0.45` delta or `-0.08` theta are preserved.
    public static func normalizeOptionGreek(_ value: Double?) -> Double? {
        guard let valid = normalizeOptionalDouble(value) else { return nil }
        if valid == -1.0 || valid == -2.0 {
            return nil
        }
        return valid
    }

    /// Maps IB non-negative option-computation metrics (`impliedVol`, `optPrice`, `pvDividend`, `undPrice`) where `< 0` (incl. `-1`, `-2`) or `DBL_MAX` means uncomputed.
    public static func normalizeNonNegativeOptionMetric(_ value: Double?) -> Double? {
        guard let valid = normalizeOptionalDouble(value), valid >= 0 else {
            return nil
        }
        return valid
    }

    /// Maps IB quote bid/ask `-1` with `size == 0` ("no quote", `GATEWAY-FACTS.md`) and `DBL_MAX` to `nil`.
    public static func normalizeQuotePrice(_ price: Double?, size: Double? = nil) -> Double? {
        guard let valid = normalizeOptionalDouble(price) else { return nil }
        if valid == -1.0, (size ?? 0) == 0 {
            return nil
        }
        if valid < 0 {
            return nil
        }
        return valid
    }

    /// Parses an IB decimal string (including fractional shares/volumes such as `"93378.555271"` or `"1.0000000000000000"`),
    /// returning `nil` on empty strings or any IB unset decimal/int/double sentinel.
    public static func parseOptionalDecimal(_ raw: String?) -> Decimal? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !invalidDecimalTokens.contains(trimmed) else { return nil }
        let cleaned = trimmed.replacingOccurrences(of: ",", with: "")
        guard !invalidDecimalTokens.contains(cleaned) else { return nil }
        if let asDouble = Double(cleaned), (!asDouble.isFinite || abs(asDouble) >= unsetDoubleThreshold) {
            return nil
        }
        guard let dec = Decimal(string: cleaned, locale: posixLocale), !dec.isNaN else {
            return nil
        }
        return dec
    }

    /// Parses an IB decimal string directly into a finite `Double`, returning `nil` for empty or sentinel values.
    public static func parseOptionalDecimalDouble(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespaces)
        guard !invalidDecimalTokens.contains(trimmed) else { return nil }
        let cleaned = trimmed.replacingOccurrences(of: ",", with: "")
        guard let value = Double(cleaned) else { return nil }
        return normalizeOptionalDouble(value)
    }

    /// Formats a `Decimal` as a plain US-POSIX decimal string with no grouping separators.
    public static func formatDecimal(_ value: Decimal) -> String {
        var copy = value
        return NSDecimalString(&copy, posixLocale)
    }
}

/// Static utilities for IB's classic NUL-delimited (`0x00`) ASCII/UTF-8 wire format.
public enum ClassicFieldCodec {
    /// Checks whether every byte in `string` satisfies IB's printable ASCII wire rule (`0x20...0x7E`, `\t`, `\n`, `\r`, and no `\0`).
    public static func isPrintableASCII(_ string: String) -> Bool {
        for byte in string.utf8 {
            let allowed = (byte >= 0x20 && byte < 0x7F) || byte == 0x09 || byte == 0x0A || byte == 0x0D
            if !allowed {
                return false
            }
        }
        return true
    }

    /// Splits a classic NUL-terminated payload into its ordered string fields.
    /// Every field in a valid classic payload must end with a `0x00` terminator.
    public static func splitFields(_ data: Data) throws -> [String] {
        if data.isEmpty {
            return []
        }
        guard data.last == 0x00 else {
            throw IBWireError.unterminatedClassicField
        }
        var result: [String] = []
        var fieldStart = data.startIndex
        var cursor = data.startIndex
        while cursor < data.endIndex {
            if data[cursor] == 0x00 {
                let slice = data[fieldStart..<cursor]
                guard let str = String(data: slice, encoding: .utf8) else {
                    throw IBWireError.invalidClassicUTF8
                }
                result.append(str)
                fieldStart = data.index(after: cursor)
            }
            cursor = data.index(after: cursor)
        }
        return result
    }

    /// Encodes an array of printable-ASCII fields into a NUL-terminated byte buffer (`field0\0field1\0...`).
    public static func encodeFields(_ fields: [String]) throws -> Data {
        var writer = ClassicFieldWriter()
        for field in fields {
            try writer.writeString(field)
        }
        return writer.data
    }

    /// Expands `\uXXXX` BMP hex escapes used by IB when `MIN_SERVER_VER_ENCODE_MSG_ASCII7` is active.
    public static func decodeUnicodeEscapes(_ text: String) -> String {
        guard text.contains("\\u") else { return text }
        var scalars: [UnicodeScalar] = []
        scalars.reserveCapacity(text.unicodeScalars.count)
        let input = Array(text.unicodeScalars)
        var index = 0
        while index < input.count {
            if input[index] == "\\",
               index + 5 < input.count,
               input[index + 1] == "u" {
                let hexChars = String(String.UnicodeScalarView(input[(index + 2)...(index + 5)]))
                if let codeUnit = UInt16(hexChars, radix: 16),
                   let scalar = UnicodeScalar(codeUnit) {
                    scalars.append(scalar)
                    index += 6
                    continue
                }
            }
            scalars.append(input[index])
            index += 1
        }
        return String(String.UnicodeScalarView(scalars))
    }
}

/// Builder for NUL-terminated (`0x00`) classic IB wire fields.
public struct ClassicFieldWriter: Sendable {
    public private(set) var data: Data

    public init(capacity: Int = 128) {
        self.data = Data(capacity: capacity)
    }

    /// Writes a printable-ASCII string field followed by `\0` (`nil` writes `""\0`).
    public mutating func writeString(_ value: String?) throws {
        if let value, !value.isEmpty {
            guard ClassicFieldCodec.isPrintableASCII(value) else {
                throw IBWireError.invalidClassicCharacter(field: value)
            }
            data.append(contentsOf: value.utf8)
        }
        data.append(0x00)
    }

    /// Writes a UTF-8 string field followed by `\0` (rejecting embedded NUL bytes only; useful for mock server headlines/errors).
    public mutating func writeRawUTF8String(_ value: String?) throws {
        if let value, !value.isEmpty {
            guard !value.utf8.contains(0x00) else {
                throw IBWireError.invalidClassicCharacter(field: value)
            }
            data.append(contentsOf: value.utf8)
        }
        data.append(0x00)
    }

    public mutating func writeInt(_ value: Int) {
        data.append(contentsOf: String(value).utf8)
        data.append(0x00)
    }

    public mutating func writeInt32(_ value: Int32) {
        data.append(contentsOf: String(value).utf8)
        data.append(0x00)
    }

    /// Writes an optional 32-bit integer, emitting `""\0` when `value == nil` or `value == Int32.max`.
    public mutating func writeOptionalInt32(_ value: Int32?) {
        if let valid = IBWireSentinels.normalizeOptionalInt32(value) {
            writeInt32(valid)
        } else {
            data.append(0x00)
        }
    }

    /// Writes an optional integer, emitting `""\0` when `value == nil` or `value == Int(Int32.max)` / `Int.max`.
    public mutating func writeOptionalInt(_ value: Int?) {
        if let valid = IBWireSentinels.normalizeOptionalInt(value) {
            writeInt(valid)
        } else {
            data.append(0x00)
        }
    }

    public mutating func writeInt64(_ value: Int64) {
        data.append(contentsOf: String(value).utf8)
        data.append(0x00)
    }

    /// Writes an optional 64-bit integer, emitting `""\0` when `value == nil` or `value == Int64.max`.
    public mutating func writeOptionalInt64(_ value: Int64?) {
        if let valid = IBWireSentinels.normalizeOptionalInt64(value) {
            writeInt64(valid)
        } else {
            data.append(0x00)
        }
    }

    /// Writes a required `Double` (`+Infinity` -> `"Infinity"\0`, `UNSET_DOUBLE` -> `""\0`).
    public mutating func writeDouble(_ value: Double) throws {
        if value == .infinity {
            data.append(contentsOf: IBWireSentinels.infinityString.utf8)
            data.append(0x00)
            return
        }
        guard !value.isNaN, value != -.infinity else {
            throw IBWireError.invalidClassicDouble(String(value))
        }
        if value == IBWireSentinels.unsetDouble {
            data.append(0x00)
            return
        }
        data.append(contentsOf: String(value).utf8)
        data.append(0x00)
    }

    /// Writes an optional `Double`, emitting `""\0` when `nil`, non-finite, or `Double.greatestFiniteMagnitude`.
    public mutating func writeOptionalDouble(_ value: Double?) {
        if let valid = IBWireSentinels.normalizeOptionalDouble(value) {
            data.append(contentsOf: String(valid).utf8)
        }
        data.append(0x00)
    }

    /// Writes an optional `Decimal`, emitting `""\0` when `nil` or `NaN`.
    public mutating func writeDecimal(_ value: Decimal?) {
        if let value, !value.isNaN {
            data.append(contentsOf: IBWireSentinels.formatDecimal(value).utf8)
        }
        data.append(0x00)
    }

    /// Writes a boolean as `"1\0"` or `"0\0"`.
    public mutating func writeBool(_ value: Bool) {
        data.append(value ? 0x31 : 0x30)
        data.append(0x00)
    }

    /// Writes an optional boolean (`"1\0"`, `"0\0"`, or `""\0` when `nil`).
    public mutating func writeOptionalBool(_ value: Bool?) {
        if let value {
            writeBool(value)
        } else {
            data.append(0x00)
        }
    }

    /// Writes IB's classic `TagValue` list string (`"k1=v1;k2=v2;"\0`, or `""\0` when empty).
    public mutating func writeTagValues(_ pairs: [(key: String, value: String)]) throws {
        if pairs.isEmpty {
            data.append(0x00)
            return
        }
        var combined = ""
        for pair in pairs {
            combined.append(pair.key)
            combined.append("=")
            combined.append(pair.value)
            combined.append(";")
        }
        try writeString(combined)
    }
}

/// Cursor-based reader for NUL-terminated (`0x00`) classic IB wire fields and sentinels.
public struct ClassicFieldReader: Sendable {
    private let data: Data
    private var cursor: Int

    public init(data: Data) {
        self.data = data
        self.cursor = data.startIndex
    }

    /// Whether unread bytes remain in the payload.
    public var hasMore: Bool {
        cursor < data.endIndex
    }

    /// Remaining unread bytes in the buffer.
    public var remainingData: Data {
        Data(data[cursor..<data.endIndex])
    }

    /// Counts how many NUL-terminated fields remain without advancing the cursor.
    public var remainingFieldCount: Int {
        guard cursor < data.endIndex else { return 0 }
        var count = 0
        for idx in cursor..<data.endIndex where data[idx] == 0x00 {
            count += 1
        }
        return count
    }

    /// Peeks the next raw field bytes (excluding the trailing NUL) without advancing the cursor.
    public func peekRawField() throws -> Data {
        guard cursor < data.endIndex else {
            throw IBWireError.classicFieldOutOfBounds
        }
        guard let nulIndex = data[cursor..<data.endIndex].firstIndex(of: 0x00) else {
            throw IBWireError.unterminatedClassicField
        }
        return Data(data[cursor..<nulIndex])
    }

    /// Reads the next raw field bytes (excluding the trailing NUL) and advances past the NUL terminator.
    public mutating func readRawField() throws -> Data {
        guard cursor < data.endIndex else {
            throw IBWireError.classicFieldOutOfBounds
        }
        guard let nulIndex = data[cursor..<data.endIndex].firstIndex(of: 0x00) else {
            throw IBWireError.unterminatedClassicField
        }
        let slice = Data(data[cursor..<nulIndex])
        cursor = data.index(after: nulIndex)
        return slice
    }

    /// Reads a UTF-8 string field (`""` when empty).
    public mutating func readString() throws -> String {
        let raw = try readRawField()
        guard let text = String(data: raw, encoding: .utf8) else {
            throw IBWireError.invalidClassicUTF8
        }
        return text
    }

    /// Reads an optional UTF-8 string field, returning `nil` when empty (`""\0`).
    public mutating func readOptionalString() throws -> String? {
        let text = try readString()
        return text.isEmpty ? nil : text
    }

    /// Reads a string field and expands any `\uXXXX` escapes.
    public mutating func readUnicodeUnescapedString() throws -> String {
        let text = try readString()
        return ClassicFieldCodec.decodeUnicodeEscapes(text)
    }

    /// Reads a required integer field (empty field `""\0` decodes to `0`, matching IB's classic `readInt()`).
    public mutating func readInt() throws -> Int {
        let text = try readString()
        if text.isEmpty {
            return 0
        }
        guard let value = Int(text) else {
            throw IBWireError.invalidClassicInteger(text)
        }
        return value
    }

    /// Reads a required 32-bit integer field (empty field `""\0` decodes to `0`).
    public mutating func readInt32() throws -> Int32 {
        let text = try readString()
        if text.isEmpty {
            return 0
        }
        guard let value = Int32(text) else {
            throw IBWireError.invalidClassicInteger(text)
        }
        return value
    }

    /// Reads an optional 32-bit integer field (`readIntMax`), returning `nil` when empty (`""\0`) or equal to `Int32.max` (`2147483647`).
    public mutating func readOptionalInt32() throws -> Int32? {
        let text = try readString()
        if text.isEmpty {
            return nil
        }
        guard let value = Int32(text) else {
            throw IBWireError.invalidClassicInteger(text)
        }
        return IBWireSentinels.normalizeOptionalInt32(value)
    }

    /// Reads an optional `Int` field, returning `nil` when empty (`""\0`) or equal to `Int32.max` / `Int.max`.
    public mutating func readOptionalInt() throws -> Int? {
        let text = try readString()
        if text.isEmpty {
            return nil
        }
        guard let value = Int(text) else {
            throw IBWireError.invalidClassicInteger(text)
        }
        return IBWireSentinels.normalizeOptionalInt(value)
    }

    /// Reads a required 64-bit integer field (empty field `""\0` decodes to `0`).
    public mutating func readInt64() throws -> Int64 {
        let text = try readString()
        if text.isEmpty {
            return 0
        }
        guard let value = Int64(text) else {
            throw IBWireError.invalidClassicInteger(text)
        }
        return value
    }

    /// Reads an optional 64-bit integer field, returning `nil` when empty (`""\0`) or equal to `Int64.max` (`9223372036854775807`).
    public mutating func readOptionalInt64() throws -> Int64? {
        let text = try readString()
        if text.isEmpty {
            return nil
        }
        guard let value = Int64(text) else {
            throw IBWireError.invalidClassicInteger(text)
        }
        return IBWireSentinels.normalizeOptionalInt64(value)
    }

    /// Reads a required `Double` field (empty field `""\0` decodes to `0.0`; `"Infinity"` decodes to `.infinity`).
    public mutating func readDouble() throws -> Double {
        let text = try readString()
        if text.isEmpty {
            return 0.0
        }
        if text == IBWireSentinels.infinityString {
            return .infinity
        }
        if text == "-Infinity" {
            return -.infinity
        }
        guard let value = Double(text), !value.isNaN else {
            throw IBWireError.invalidClassicDouble(text)
        }
        return value
    }

    /// Reads an optional `Double` field (`readDoubleMax`), returning `nil` when empty (`""\0`), non-finite, or `Double.greatestFiniteMagnitude`.
    public mutating func readOptionalDouble() throws -> Double? {
        let text = try readString()
        if text.isEmpty || text == IBWireSentinels.infinityString || text == "-Infinity" || text.caseInsensitiveCompare("nan") == .orderedSame {
            return nil
        }
        guard let value = Double(text) else {
            throw IBWireError.invalidClassicDouble(text)
        }
        return IBWireSentinels.normalizeOptionalDouble(value)
    }

    /// Reads an option greek field (`delta`, `gamma`, `vega`, `theta`), mapping empty, `-1`, `-2`, and `DBL_MAX` sentinels to `nil`.
    public mutating func readOptionGreek() throws -> Double? {
        let value = try readOptionalDouble()
        return IBWireSentinels.normalizeOptionGreek(value)
    }

    /// Reads a non-negative option-computation metric (`impliedVol`, `optPrice`, `pvDividend`, `undPrice`), mapping `< 0` (`-1`, `-2`) and `DBL_MAX` to `nil`.
    public mutating func readNonNegativeOptionMetric() throws -> Double? {
        let value = try readOptionalDouble()
        return IBWireSentinels.normalizeNonNegativeOptionMetric(value)
    }

    /// Reads an optional `Decimal` field (sizes, volumes, positions), returning `nil` on empty or any IB decimal/int/double sentinel.
    public mutating func readOptionalDecimal() throws -> Decimal? {
        let text = try readString()
        if text.isEmpty {
            return nil
        }
        if let parsed = IBWireSentinels.parseOptionalDecimal(text) {
            return parsed
        }
        // Distinguish recognized sentinels (which normalize to nil) from malformed non-numeric garbage.
        if Double(text) != nil
            || text == IBWireSentinels.unsetDecimalString
            || text.caseInsensitiveCompare("nan") == .orderedSame
            || text == IBWireSentinels.infinityString
            || text == "-Infinity" {
            return nil
        }
        throw IBWireError.invalidClassicDouble(text)
    }

    /// Reads an optional decimal string directly as a finite `Double` (for fractional share/volume fields).
    public mutating func readOptionalDecimalDouble() throws -> Double? {
        let text = try readString()
        if text.isEmpty {
            return nil
        }
        if let parsed = IBWireSentinels.parseOptionalDecimalDouble(text) {
            return parsed
        }
        if text == IBWireSentinels.unsetDecimalString
            || Double(text) != nil
            || text.caseInsensitiveCompare("nan") == .orderedSame
            || text == IBWireSentinels.infinityString
            || text == "-Infinity" {
            return nil
        }
        throw IBWireError.invalidClassicDouble(text)
    }

    /// Reads a boolean field (`""` or `"0"` or `"false"` -> `false`; non-zero int or `"true"` -> `true`).
    public mutating func readBool() throws -> Bool {
        let text = try readString()
        if text.isEmpty || text == "0" || text.caseInsensitiveCompare("false") == .orderedSame {
            return false
        }
        if text == "1" || text.caseInsensitiveCompare("true") == .orderedSame {
            return true
        }
        if let intVal = Int(text) {
            return intVal != 0
        }
        throw IBWireError.invalidClassicBoolean(text)
    }

    /// Reads an optional boolean field, returning `nil` when empty (`""\0`) or `Int32.max` (`"2147483647"`).
    public mutating func readOptionalBool() throws -> Bool? {
        let text = try readString()
        if text.isEmpty {
            return nil
        }
        if let intVal = Int32(text) {
            if intVal == IBWireSentinels.unsetInt32 {
                return nil
            }
            return intVal != 0
        }
        if text.caseInsensitiveCompare("true") == .orderedSame {
            return true
        }
        if text.caseInsensitiveCompare("false") == .orderedSame {
            return false
        }
        throw IBWireError.invalidClassicBoolean(text)
    }

    /// Parses a classic `"k1=v1;k2=v2;"\0` `TagValue` list field.
    public mutating func readTagValues() throws -> [(key: String, value: String)] {
        let raw = try readString()
        guard !raw.isEmpty else { return [] }
        var out: [(key: String, value: String)] = []
        for segment in raw.split(separator: ";", omittingEmptySubsequences: true) {
            if let eq = segment.firstIndex(of: "=") {
                let key = String(segment[..<eq])
                let value = String(segment[segment.index(after: eq)...])
                out.append((key: key, value: value))
            }
        }
        return out
    }
}
