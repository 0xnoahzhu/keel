import Foundation

/// Cuts the bytes of a statement into lines and fields.
///
/// A line always ends at its end: a quotation mark that was never closed costs its own line and not the rest of the file.
/// (IBKR writes no line breaks into fields.)
struct StatementLines: Sequence, IteratorProtocol {
    struct Line {
        /// Counted from 1.
        let number: Int
        let fields: [String]
        /// `false` when a quotation mark is not closed or something stands behind a closed one.
        let isWhole: Bool
    }

    private let bytes: [UInt8]
    private var position = 0
    private var number = 0

    init(_ data: Data) {
        bytes = data.starts(with: [0xEF, 0xBB, 0xBF]) ? [UInt8](data.dropFirst(3)) : [UInt8](data)
    }

    /// The next line that is not empty.
    mutating func next() -> Line? {
        while position < bytes.count {
            let start = position
            while position < bytes.count, bytes[position] != 0x0A, bytes[position] != 0x0D { position += 1 }
            let end = position
            if position < bytes.count {
                position += bytes[position] == 0x0D && position + 1 < bytes.count && bytes[position + 1] == 0x0A ? 2 : 1
            }
            number += 1
            if start < end { return line(start..<end) }
        }
        return nil
    }

    private func line(_ range: Range<Int>) -> Line {
        var fields: [String] = []
        var isWhole = true
        var place = range.lowerBound
        while true {
            if place < range.upperBound, bytes[place] == UInt8(ascii: "\"") {
                var field: [UInt8] = []
                var isClosed = false
                place += 1
                while place < range.upperBound {
                    if bytes[place] != UInt8(ascii: "\"") {
                        field.append(bytes[place])
                        place += 1
                    } else if place + 1 < range.upperBound, bytes[place + 1] == UInt8(ascii: "\"") {
                        field.append(bytes[place])
                        place += 2
                    } else {
                        isClosed = true
                        place += 1
                        break
                    }
                }
                if !isClosed || (place < range.upperBound && bytes[place] != UInt8(ascii: ",")) { isWhole = false }
                while place < range.upperBound, bytes[place] != UInt8(ascii: ",") { place += 1 }
                fields.append(Self.text(field[...]))
            } else {
                let start = place
                while place < range.upperBound, bytes[place] != UInt8(ascii: ",") { place += 1 }
                fields.append(Self.text(bytes[start..<place]))
            }
            guard place < range.upperBound else { break }
            place += 1
        }
        return Line(number: number, fields: fields, isWhole: isWhole)
    }

    private static func text(_ bytes: ArraySlice<UInt8>) -> String {
        var bytes = bytes
        while let first = bytes.first, first == 0x20 || first == 0x09 { bytes.removeFirst() }
        while let last = bytes.last, last == 0x20 || last == 0x09 { bytes.removeLast() }
        return String(decoding: bytes, as: UTF8.self)
    }
}
