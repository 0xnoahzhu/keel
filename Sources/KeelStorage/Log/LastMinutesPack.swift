import Compression
import Foundation

/// Several messages of the last minutes, packed into one record (`A103`): the length of the whole (4 bytes), then raw DEFLATE, which
/// `docs/dev/log.py` reads too.
enum LastMinutesPack {
    /// The form of a record that holds other records.
    static let form: UInt8 = 2

    /// `nil` when it would not become smaller.
    static func packed(_ whole: [UInt8]) -> [UInt8]? {
        guard whole.count > 64 else { return nil }
        let size = whole.count
        var room = [UInt8](repeating: 0, count: size)
        let count = compression_encode_buffer(&room, size, whole, whole.count, nil, COMPRESSION_ZLIB)
        guard count > 0 else { return nil }
        return withUnsafeBytes(of: UInt32(whole.count).littleEndian) { [UInt8]($0) } + room.prefix(count)
    }

    static func unpacked(_ packed: [UInt8]) -> [UInt8]? {
        guard packed.count > 4 else { return nil }
        let count = packed.prefix(4).reversed().reduce(0) { $0 << 8 | Int($1) }
        // No pack is larger than the smallest file it could stand in.
        guard count > 0, count <= 64_000_000 else { return nil }
        let body = Array(packed.dropFirst(4))
        var whole = [UInt8](repeating: 0, count: count)
        return compression_decode_buffer(&whole, count, body, body.count, nil, COMPRESSION_ZLIB) == count ? whole : nil
    }
}
