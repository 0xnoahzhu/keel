import Foundation

/// Protocol Buffers binary wire types (`(fieldNumber << 3) | wireType`).
public enum ProtoWireType: UInt8, Sendable, Hashable {
    /// Base-128 varint (`int32`, `int64`, `uint32`, `uint64`, `sint32`, `sint64`, `bool`, `enum`).
    case varint = 0
    /// 64-bit little-endian fixed width (`fixed64`, `sfixed64`, `double`).
    case fixed64 = 1
    /// Length-delimited bytes (`string`, `bytes`, embedded sub-messages, `map` entries, packed repeated scalars).
    case lengthDelimited = 2
    /// Deprecated proto2 group start marker.
    case startGroup = 3
    /// Deprecated proto2 group end marker.
    case endGroup = 4
    /// 32-bit little-endian fixed width (`fixed32`, `sfixed32`, `float`).
    case fixed32 = 5
}

/// Decoded Protocol Buffers field tag pairing a 1-based `fieldNumber` with its `ProtoWireType`.
public struct ProtoFieldTag: Sendable, Hashable {
    public static let maxFieldNumber: Int = 0x1FFF_FFFF // (1 << 29) - 1

    public let fieldNumber: Int
    public let wireType: ProtoWireType

    public init(fieldNumber: Int, wireType: ProtoWireType) throws {
        guard fieldNumber >= 1 && fieldNumber <= Self.maxFieldNumber else {
            throw IBWireError.invalidProtoFieldNumber(fieldNumber)
        }
        self.fieldNumber = fieldNumber
        self.wireType = wireType
    }
}

/// ZigZag signed-integer transformations for `sint32` and `sint64` Protobuf fields.
public enum ProtoZigZag {
    /// Maps signed 32-bit integers to unsigned 32-bit varints (`0 -> 0`, `-1 -> 1`, `1 -> 2`, `-2 -> 3`).
    public static func encode32(_ value: Int32) -> UInt32 {
        UInt32(bitPattern: (value << 1) ^ (value >> 31))
    }

    /// Inverse of `encode32(_:)`.
    public static func decode32(_ raw: UInt32) -> Int32 {
        Int32(bitPattern: (raw >> 1) ^ (0 &- (raw & 1)))
    }

    /// Maps signed 64-bit integers to unsigned 64-bit varints (`0 -> 0`, `-1 -> 1`, `1 -> 2`, `-2 -> 3`).
    public static func encode64(_ value: Int64) -> UInt64 {
        UInt64(bitPattern: (value << 1) ^ (value >> 63))
    }

    /// Inverse of `encode64(_:)`.
    public static func decode64(_ raw: UInt64) -> Int64 {
        Int64(bitPattern: (raw >> 1) ^ (0 &- (raw & 1)))
    }
}

/// Zero-dependency binary Protocol Buffers encoder omitting unset (`nil`) fields (`PLAN.md` §1.6, `T09`).
///
/// Every IB `.proto` schema uses explicit `optional` field presence:
/// - Passing `nil` emits **zero bytes** (no tag, no default placeholder).
/// - Passing a non-`nil` value (including `0`, `0.0`, `false`, or `""`) emits its field tag and encoded value so `hasField()` is true on the receiver.
public struct ProtoWriter: Sendable {
    public private(set) var data: Data

    public init(capacity: Int = 64) {
        self.data = Data(capacity: capacity)
    }

    /// Whether zero bytes have been written so far.
    public var isEmpty: Bool {
        data.isEmpty
    }

    // MARK: - Low-Level Primitive Writers

    /// Writes an unsigned 64-bit integer in base-128 varint form (1 to 10 bytes).
    public mutating func writeRawVarint(_ value: UInt64) {
        var remaining = value
        while remaining >= 0x80 {
            data.append(UInt8((remaining & 0x7F) | 0x80))
            remaining >>= 7
        }
        data.append(UInt8(remaining))
    }

    /// Writes a field tag `((fieldNumber << 3) | wireType)` as a varint.
    public mutating func writeRawTag(fieldNumber: Int, wireType: ProtoWireType) {
        precondition(fieldNumber >= 1 && fieldNumber <= ProtoFieldTag.maxFieldNumber, "Invalid Protobuf field number \(fieldNumber)")
        let rawTag = (UInt64(fieldNumber) << 3) | UInt64(wireType.rawValue)
        writeRawVarint(rawTag)
    }

    /// Writes a 32-bit little-endian integer.
    public mutating func writeRawFixed32(_ value: UInt32) {
        let le = value.littleEndian
        withUnsafeBytes(of: le) { ptr in
            data.append(contentsOf: ptr)
        }
    }

    /// Writes a 64-bit little-endian integer.
    public mutating func writeRawFixed64(_ value: UInt64) {
        let le = value.littleEndian
        withUnsafeBytes(of: le) { ptr in
            data.append(contentsOf: ptr)
        }
    }

    /// Appends raw unframed bytes directly.
    public mutating func writeRawBytes(_ bytes: Data) {
        data.append(bytes)
    }

    // MARK: - Tagged Optional Field Writers (Omit When `nil`)

    public mutating func writeVarint(fieldNumber: Int, _ value: UInt64?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .varint)
        writeRawVarint(value)
    }

    /// Writes an `optional int32` field (negative values are sign-extended to 64-bit 10-byte varints per the Protobuf wire spec).
    public mutating func writeInt32(fieldNumber: Int, _ value: Int32?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .varint)
        writeRawVarint(UInt64(bitPattern: Int64(value)))
    }

    /// Writes an `optional int64` field.
    public mutating func writeInt64(fieldNumber: Int, _ value: Int64?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .varint)
        writeRawVarint(UInt64(bitPattern: value))
    }

    /// Writes an `optional uint32` field.
    public mutating func writeUInt32(fieldNumber: Int, _ value: UInt32?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .varint)
        writeRawVarint(UInt64(value))
    }

    /// Writes an `optional uint64` field.
    public mutating func writeUInt64(fieldNumber: Int, _ value: UInt64?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .varint)
        writeRawVarint(value)
    }

    /// Writes a ZigZag-encoded `optional sint32` field.
    public mutating func writeSInt32(fieldNumber: Int, _ value: Int32?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .varint)
        writeRawVarint(UInt64(ProtoZigZag.encode32(value)))
    }

    /// Writes a ZigZag-encoded `optional sint64` field.
    public mutating func writeSInt64(fieldNumber: Int, _ value: Int64?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .varint)
        writeRawVarint(ProtoZigZag.encode64(value))
    }

    /// Writes an `optional bool` field (`false` -> `0`, `true` -> `1`; `nil` -> 0 bytes emitted).
    public mutating func writeBool(fieldNumber: Int, _ value: Bool?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .varint)
        data.append(value ? 0x01 : 0x00)
    }

    /// Writes an `optional bool` field only when `value == true` (emitting zero bytes for both `nil` and `false`).
    public mutating func writeTrueBool(fieldNumber: Int, _ value: Bool?) {
        guard value == true else { return }
        writeBool(fieldNumber: fieldNumber, true)
    }

    /// Writes an `optional fixed32` field.
    public mutating func writeFixed32(fieldNumber: Int, _ value: UInt32?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .fixed32)
        writeRawFixed32(value)
    }

    /// Writes an `optional sfixed32` field.
    public mutating func writeSFixed32(fieldNumber: Int, _ value: Int32?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .fixed32)
        writeRawFixed32(UInt32(bitPattern: value))
    }

    /// Writes an `optional fixed64` field.
    public mutating func writeFixed64(fieldNumber: Int, _ value: UInt64?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .fixed64)
        writeRawFixed64(value)
    }

    /// Writes an `optional sfixed64` field.
    public mutating func writeSFixed64(fieldNumber: Int, _ value: Int64?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .fixed64)
        writeRawFixed64(UInt64(bitPattern: value))
    }

    /// Writes an `optional float` (IEEE-754 32-bit little-endian) field.
    public mutating func writeFloat(fieldNumber: Int, _ value: Float?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .fixed32)
        writeRawFixed32(value.bitPattern)
    }

    /// Writes an `optional double` (IEEE-754 64-bit little-endian) field.
    public mutating func writeDouble(fieldNumber: Int, _ value: Double?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .fixed64)
        writeRawFixed64(value.bitPattern)
    }

    /// Writes an `optional bytes` field (`nil` -> 0 bytes emitted; empty `Data()` -> tag + `0x00` length).
    public mutating func writeBytes(fieldNumber: Int, _ value: Data?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .lengthDelimited)
        writeRawVarint(UInt64(value.count))
        data.append(value)
    }

    /// Writes an `optional string` UTF-8 field (`nil` -> 0 bytes emitted; `""` -> tag + `0x00` length).
    public mutating func writeString(fieldNumber: Int, _ value: String?) {
        guard let value else { return }
        writeRawTag(fieldNumber: fieldNumber, wireType: .lengthDelimited)
        let utf8 = value.utf8
        writeRawVarint(UInt64(utf8.count))
        data.append(contentsOf: utf8)
    }

    /// Writes an `optional string` field only when non-`nil` and non-empty.
    public mutating func writeNonEmptyString(fieldNumber: Int, _ value: String?) {
        guard let value, !value.isEmpty else { return }
        writeString(fieldNumber: fieldNumber, value)
    }

    /// Writes an embedded sub-message (`nil` -> 0 bytes emitted; non-`nil` `Data()` -> tag + `0x00` length).
    public mutating func writeSubmessage(fieldNumber: Int, _ encodedMessage: Data?) {
        writeBytes(fieldNumber: fieldNumber, encodedMessage)
    }

    /// Encodes a nested sub-message with a fresh `ProtoWriter`. When `omitIfEmpty` is `true`, emits zero bytes if the nested writer produced no fields.
    public mutating func writeNestedMessage(
        fieldNumber: Int,
        omitIfEmpty: Bool = false,
        _ build: (inout ProtoWriter) throws -> Void
    ) rethrows {
        var child = ProtoWriter()
        try build(&child)
        if omitIfEmpty && child.isEmpty {
            return
        }
        writeSubmessage(fieldNumber: fieldNumber, child.data)
    }

    // MARK: - Repeated & Map Field Writers

    /// Writes a proto3 packed `repeated int32` field (emitting zero bytes when `values` is empty).
    public mutating func writePackedInt32(fieldNumber: Int, _ values: [Int32]) {
        guard !values.isEmpty else { return }
        var packed = ProtoWriter(capacity: values.count * 2)
        for value in values {
            packed.writeRawVarint(UInt64(bitPattern: Int64(value)))
        }
        writeBytes(fieldNumber: fieldNumber, packed.data)
    }

    /// Writes a proto3 packed `repeated int64` field (emitting zero bytes when `values` is empty).
    public mutating func writePackedInt64(fieldNumber: Int, _ values: [Int64]) {
        guard !values.isEmpty else { return }
        var packed = ProtoWriter(capacity: values.count * 4)
        for value in values {
            packed.writeRawVarint(UInt64(bitPattern: value))
        }
        writeBytes(fieldNumber: fieldNumber, packed.data)
    }

    /// Writes a proto3 packed ZigZag `repeated sint32` field (emitting zero bytes when `values` is empty).
    public mutating func writePackedSInt32(fieldNumber: Int, _ values: [Int32]) {
        guard !values.isEmpty else { return }
        var packed = ProtoWriter(capacity: values.count * 2)
        for value in values {
            packed.writeRawVarint(UInt64(ProtoZigZag.encode32(value)))
        }
        writeBytes(fieldNumber: fieldNumber, packed.data)
    }

    /// Writes a proto3 packed ZigZag `repeated sint64` field (emitting zero bytes when `values` is empty).
    public mutating func writePackedSInt64(fieldNumber: Int, _ values: [Int64]) {
        guard !values.isEmpty else { return }
        var packed = ProtoWriter(capacity: values.count * 4)
        for value in values {
            packed.writeRawVarint(ProtoZigZag.encode64(value))
        }
        writeBytes(fieldNumber: fieldNumber, packed.data)
    }

    /// Writes a proto3 packed `repeated fixed64` field (emitting zero bytes when `values` is empty).
    public mutating func writePackedFixed64(fieldNumber: Int, _ values: [UInt64]) {
        guard !values.isEmpty else { return }
        var packed = ProtoWriter(capacity: values.count * 8)
        for value in values {
            packed.writeRawFixed64(value)
        }
        writeBytes(fieldNumber: fieldNumber, packed.data)
    }

    /// Writes a proto3 packed `repeated double` field (emitting zero bytes when `values` is empty).
    public mutating func writePackedDouble(fieldNumber: Int, _ values: [Double]) {
        guard !values.isEmpty else { return }
        var packed = ProtoWriter(capacity: values.count * 8)
        for value in values {
            packed.writeRawFixed64(value.bitPattern)
        }
        writeBytes(fieldNumber: fieldNumber, packed.data)
    }

    /// Writes a `repeated string` field (emitting zero bytes when `values` is empty).
    public mutating func writeRepeatedStrings(fieldNumber: Int, _ values: [String]) {
        for value in values {
            writeString(fieldNumber: fieldNumber, value)
        }
    }

    /// Writes a `repeated` sub-message field (emitting zero bytes when `messages` is empty).
    public mutating func writeRepeatedSubmessages(fieldNumber: Int, _ messages: [Data]) {
        for message in messages {
            writeSubmessage(fieldNumber: fieldNumber, message)
        }
    }

    /// Writes a deterministic `map<string, string>` field (keys sorted lexicographically; zero bytes when `entries` is empty).
    public mutating func writeStringMap(fieldNumber: Int, _ entries: [String: String]) {
        guard !entries.isEmpty else { return }
        for key in entries.keys.sorted() {
            let value = entries[key] ?? ""
            writeNestedMessage(fieldNumber: fieldNumber) { entry in
                entry.writeString(fieldNumber: 1, key)
                entry.writeString(fieldNumber: 2, value)
            }
        }
    }
}

/// Zero-dependency binary Protocol Buffers slice reader (`PLAN.md` §1.6, `T09`).
public struct ProtoReader: Sendable {
    public static let defaultMaxRecursionDepth: Int = 64

    private let data: Data
    private var cursor: Int
    private let endOffset: Int
    private let recursionDepth: Int
    private let maxRecursionDepth: Int

    public init(
        data: Data,
        maxRecursionDepth: Int = ProtoReader.defaultMaxRecursionDepth
    ) {
        self.data = data
        self.cursor = data.startIndex
        self.endOffset = data.endIndex
        self.recursionDepth = 0
        self.maxRecursionDepth = maxRecursionDepth
    }

    private init(
        data: Data,
        startOffset: Int,
        endOffset: Int,
        recursionDepth: Int,
        maxRecursionDepth: Int
    ) {
        self.data = data
        self.cursor = startOffset
        self.endOffset = endOffset
        self.recursionDepth = recursionDepth
        self.maxRecursionDepth = maxRecursionDepth
    }

    /// Whether all bytes in this message or sub-message slice have been consumed.
    public var isAtEnd: Bool {
        cursor >= endOffset
    }

    /// Number of unread bytes remaining in this slice.
    public var remainingByteCount: Int {
        endOffset - cursor
    }

    // MARK: - Tag & Primitive Readers

    /// Reads the next `(fieldNumber, wireType)` tag, or returns `nil` when `isAtEnd`.
    public mutating func nextTag() throws -> ProtoFieldTag? {
        guard !isAtEnd else { return nil }
        let raw = try readRawVarint()
        guard raw <= UInt64(UInt32.max) else {
            throw IBWireError.protoIntegerOutOfRange(raw)
        }
        let wireBits = UInt8(raw & 0x07)
        guard let wireType = ProtoWireType(rawValue: wireBits) else {
            throw IBWireError.invalidProtoWireType(wireBits)
        }
        if wireType == .startGroup || wireType == .endGroup {
            throw IBWireError.unsupportedProtoGroupWireType(wireBits)
        }
        let fieldNumber = Int(raw >> 3)
        return try ProtoFieldTag(fieldNumber: fieldNumber, wireType: wireType)
    }

    /// Reads an unsigned 64-bit base-128 varint (up to 10 bytes, rejecting 65+ bit overflows).
    public mutating func readRawVarint() throws -> UInt64 {
        var result: UInt64 = 0
        var shift: UInt64 = 0
        while shift < 64 {
            guard cursor < endOffset else {
                throw IBWireError.truncatedProtoField
            }
            let byte = data[cursor]
            cursor += 1
            if shift == 63 && byte > 0x01 {
                throw IBWireError.malformedProtoVarint
            }
            result |= UInt64(byte & 0x7F) << shift
            if (byte & 0x80) == 0 {
                return result
            }
            shift += 7
        }
        throw IBWireError.malformedProtoVarint
    }

    /// Reads a signed `int32` varint (accepting both standard 10-byte sign-extended negative `int32` and 5-byte unsigned-cast 32-bit values,
    /// while rejecting out-of-range 64-bit integers).
    public mutating func readInt32() throws -> Int32 {
        let raw = try readRawVarint()
        let signed64 = Int64(bitPattern: raw)
        if signed64 >= Int64(Int32.min) && signed64 <= Int64(Int32.max) {
            return Int32(signed64)
        }
        if raw <= UInt64(UInt32.max) {
            return Int32(bitPattern: UInt32(raw))
        }
        throw IBWireError.protoIntegerOutOfRange(raw)
    }

    /// Reads a signed `int64` varint.
    public mutating func readInt64() throws -> Int64 {
        Int64(bitPattern: try readRawVarint())
    }

    /// Reads an unsigned `uint32` varint.
    public mutating func readUInt32() throws -> UInt32 {
        let raw = try readRawVarint()
        guard raw <= UInt64(UInt32.max) else {
            throw IBWireError.protoIntegerOutOfRange(raw)
        }
        return UInt32(raw)
    }

    /// Reads an unsigned `uint64` varint.
    public mutating func readUInt64() throws -> UInt64 {
        try readRawVarint()
    }

    /// Reads a ZigZag-encoded signed `sint32` varint.
    public mutating func readSInt32() throws -> Int32 {
        let raw = try readUInt32()
        return ProtoZigZag.decode32(raw)
    }

    /// Reads a ZigZag-encoded signed `sint64` varint.
    public mutating func readSInt64() throws -> Int64 {
        let raw = try readRawVarint()
        return ProtoZigZag.decode64(raw)
    }

    /// Reads a `bool` varint (`0` -> `false`, non-zero -> `true`).
    public mutating func readBool() throws -> Bool {
        (try readRawVarint()) != 0
    }

    /// Reads a 4-byte little-endian `fixed32`.
    public mutating func readFixed32() throws -> UInt32 {
        guard remainingByteCount >= 4 else {
            throw IBWireError.truncatedProtoField
        }
        let b0 = UInt32(data[cursor])
        let b1 = UInt32(data[cursor + 1]) << 8
        let b2 = UInt32(data[cursor + 2]) << 16
        let b3 = UInt32(data[cursor + 3]) << 24
        cursor += 4
        return b0 | b1 | b2 | b3
    }

    /// Reads a 4-byte little-endian `sfixed32`.
    public mutating func readSFixed32() throws -> Int32 {
        Int32(bitPattern: try readFixed32())
    }

    /// Reads an 8-byte little-endian `fixed64`.
    public mutating func readFixed64() throws -> UInt64 {
        guard remainingByteCount >= 8 else {
            throw IBWireError.truncatedProtoField
        }
        var value: UInt64 = 0
        for i in 0..<8 {
            value |= UInt64(data[cursor + i]) << UInt64(i * 8)
        }
        cursor += 8
        return value
    }

    /// Reads an 8-byte little-endian `sfixed64`.
    public mutating func readSFixed64() throws -> Int64 {
        Int64(bitPattern: try readFixed64())
    }

    /// Reads an IEEE-754 32-bit little-endian `float`.
    public mutating func readFloat() throws -> Float {
        Float(bitPattern: try readFixed32())
    }

    /// Reads an IEEE-754 64-bit little-endian `double`.
    public mutating func readDouble() throws -> Double {
        Double(bitPattern: try readFixed64())
    }

    /// Reads a length-delimited `Data` field after bounds-checking the declared length against `remainingByteCount`.
    public mutating func readBytes() throws -> Data {
        let sliceRange = try readLengthDelimitedRange()
        return Data(data[sliceRange])
    }

    /// Reads a length-delimited UTF-8 `String` field.
    public mutating func readString() throws -> String {
        let sliceRange = try readLengthDelimitedRange()
        guard let str = String(data: data[sliceRange], encoding: .utf8) else {
            throw IBWireError.invalidProtoUTF8
        }
        return str
    }

    /// Reads a length-delimited embedded sub-message as a bounded `ProtoReader` without copying underlying bytes.
    public mutating func readSubmessage() throws -> ProtoReader {
        let nextDepth = recursionDepth + 1
        guard nextDepth <= maxRecursionDepth else {
            throw IBWireError.protoRecursionLimitExceeded(maxDepth: maxRecursionDepth)
        }
        let sliceRange = try readLengthDelimitedRange()
        return ProtoReader(
            data: data,
            startOffset: sliceRange.lowerBound,
            endOffset: sliceRange.upperBound,
            recursionDepth: nextDepth,
            maxRecursionDepth: maxRecursionDepth
        )
    }

    // MARK: - Repeated (Packed + Unpacked) & Map Field Readers

    /// Appends one or more `int32` elements from either packed (`.lengthDelimited`) or unpacked (`.varint`) wire form.
    public mutating func readRepeatedInt32(wireType: ProtoWireType, into values: inout [Int32]) throws {
        switch wireType {
        case .varint:
            values.append(try readInt32())
        case .lengthDelimited:
            var sub = try readSubmessage()
            while !sub.isAtEnd {
                values.append(try sub.readInt32())
            }
        default:
            throw IBWireError.unexpectedProtoWireType(expected: ProtoWireType.lengthDelimited.rawValue, actual: wireType.rawValue)
        }
    }

    /// Appends one or more `int64` elements from either packed (`.lengthDelimited`) or unpacked (`.varint`) wire form.
    public mutating func readRepeatedInt64(wireType: ProtoWireType, into values: inout [Int64]) throws {
        switch wireType {
        case .varint:
            values.append(try readInt64())
        case .lengthDelimited:
            var sub = try readSubmessage()
            while !sub.isAtEnd {
                values.append(try sub.readInt64())
            }
        default:
            throw IBWireError.unexpectedProtoWireType(expected: ProtoWireType.lengthDelimited.rawValue, actual: wireType.rawValue)
        }
    }

    /// Appends one or more ZigZag `sint32` elements from either packed (`.lengthDelimited`) or unpacked (`.varint`) wire form.
    public mutating func readRepeatedSInt32(wireType: ProtoWireType, into values: inout [Int32]) throws {
        switch wireType {
        case .varint:
            values.append(try readSInt32())
        case .lengthDelimited:
            var sub = try readSubmessage()
            while !sub.isAtEnd {
                values.append(try sub.readSInt32())
            }
        default:
            throw IBWireError.unexpectedProtoWireType(expected: ProtoWireType.lengthDelimited.rawValue, actual: wireType.rawValue)
        }
    }

    /// Appends one or more ZigZag `sint64` elements from either packed (`.lengthDelimited`) or unpacked (`.varint`) wire form.
    public mutating func readRepeatedSInt64(wireType: ProtoWireType, into values: inout [Int64]) throws {
        switch wireType {
        case .varint:
            values.append(try readSInt64())
        case .lengthDelimited:
            var sub = try readSubmessage()
            while !sub.isAtEnd {
                values.append(try sub.readSInt64())
            }
        default:
            throw IBWireError.unexpectedProtoWireType(expected: ProtoWireType.lengthDelimited.rawValue, actual: wireType.rawValue)
        }
    }

    /// Appends one or more `fixed64` elements from either packed (`.lengthDelimited`) or unpacked (`.fixed64`) wire form.
    public mutating func readRepeatedFixed64(wireType: ProtoWireType, into values: inout [UInt64]) throws {
        switch wireType {
        case .fixed64:
            values.append(try readFixed64())
        case .lengthDelimited:
            var sub = try readSubmessage()
            while !sub.isAtEnd {
                values.append(try sub.readFixed64())
            }
        default:
            throw IBWireError.unexpectedProtoWireType(expected: ProtoWireType.lengthDelimited.rawValue, actual: wireType.rawValue)
        }
    }

    /// Appends one or more `double` elements from either packed (`.lengthDelimited`) or unpacked (`.fixed64`) wire form.
    public mutating func readRepeatedDouble(wireType: ProtoWireType, into values: inout [Double]) throws {
        switch wireType {
        case .fixed64:
            values.append(try readDouble())
        case .lengthDelimited:
            var sub = try readSubmessage()
            while !sub.isAtEnd {
                values.append(try sub.readDouble())
            }
        default:
            throw IBWireError.unexpectedProtoWireType(expected: ProtoWireType.lengthDelimited.rawValue, actual: wireType.rawValue)
        }
    }

    /// Decodes a single `map<string, string>` entry sub-message (`{ 1: key, 2: value }`) into `entries`.
    public mutating func readStringMapEntry(into entries: inout [String: String]) throws {
        var sub = try readSubmessage()
        var key = ""
        var value = ""
        while let tag = try sub.nextTag() {
            switch (tag.fieldNumber, tag.wireType) {
            case (1, .lengthDelimited):
                key = try sub.readString()
            case (2, .lengthDelimited):
                value = try sub.readString()
            default:
                try sub.skipField(wireType: tag.wireType)
            }
        }
        entries[key] = value
    }

    /// Advances past an unknown field of `wireType` for forward compatibility with newer server schemas.
    public mutating func skipField(wireType: ProtoWireType) throws {
        switch wireType {
        case .varint:
            _ = try readRawVarint()
        case .fixed64:
            guard remainingByteCount >= 8 else {
                throw IBWireError.truncatedProtoField
            }
            cursor += 8
        case .lengthDelimited:
            _ = try readLengthDelimitedRange()
        case .fixed32:
            guard remainingByteCount >= 4 else {
                throw IBWireError.truncatedProtoField
            }
            cursor += 4
        case .startGroup, .endGroup:
            throw IBWireError.unsupportedProtoGroupWireType(wireType.rawValue)
        }
    }

    // MARK: - Private Length Helper

    private mutating func readLengthDelimitedRange() throws -> Range<Int> {
        let rawLength = try readRawVarint()
        let signed = Int64(bitPattern: rawLength)
        if signed < 0 {
            throw IBWireError.negativeProtoLength(signed)
        }
        guard rawLength <= UInt64(remainingByteCount) else {
            throw IBWireError.truncatedProtoField
        }
        let length = Int(rawLength)
        let start = cursor
        let end = cursor + length
        cursor = end
        return start..<end
    }
}
