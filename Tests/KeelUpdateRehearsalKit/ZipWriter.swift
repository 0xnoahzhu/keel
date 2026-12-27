import Foundation
import zlib

/// Writes archives, whole ones and ones that lie: each entry says about itself what the test wants.
package struct ZipWriter {
    package struct Entry {
        package var name: String
        package var data = Data()
        package var mode: UInt32 = 0o100644
        package var isDeflated = false
        /// What the list says, when it is not the truth.
        package var size: UInt32?
        package var checksum: UInt32?
        package var nameInEntry: String?
        package var flags: UInt16 = 0

        package init(_ name: String, _ data: Data = Data(), mode: UInt32 = 0o100644, isDeflated: Bool = false) {
            self.name = name
            self.data = data
            self.mode = mode
            self.isDeflated = isDeflated
        }

        package static func link(_ name: String, to target: String) -> Entry { Entry(name, Data(target.utf8), mode: 0o120755) }
    }

    package static func archive(_ entries: [Entry]) -> Data {
        var body = Data(), list = Data()
        for entry in entries {
            let packed = entry.isDeflated ? deflated(entry.data) : entry.data
            let sum = entry.checksum ?? UInt32(entry.data.withUnsafeBytes { crc32(0, $0.bindMemory(to: UInt8.self).baseAddress, UInt32($0.count)) })
            let size = entry.size ?? UInt32(entry.data.count)
            let start = UInt32(body.count)
            func middle(_ name: Data) -> Data {
                little(UInt16(entry.isDeflated ? 8 : 0)) + little(UInt32(0)) + little(sum) + little(UInt32(packed.count)) + little(size) + little(UInt16(name.count))
            }
            let inside = Data((entry.nameInEntry ?? entry.name).utf8), name = Data(entry.name.utf8)
            body += little(UInt32(0x0403_4b50)) + little(UInt16(20)) + little(entry.flags) + middle(inside) + little(UInt16(0)) + inside + packed
            list += little(UInt32(0x0201_4b50)) + little(UInt16(0x0314)) + little(UInt16(20)) + little(entry.flags) + middle(name)
            list += little(UInt16(0)) + little(UInt16(0)) + little(UInt16(0)) + little(UInt16(0)) + little(entry.mode << 16) + little(start) + name
        }
        let count = little(UInt16(entries.count))
        return body + list + little(UInt32(0x0605_4b50)) + little(UInt32(0)) + count + count + little(UInt32(list.count)) + little(UInt32(body.count)) + little(UInt16(0))
    }

    /// Every file, folder and link of `<folder>/<name>`.
    package static func entries(of name: String, in folder: URL, isDeflated: Bool = false) throws -> [Entry] {
        let files = FileManager.default
        let root = folder.appending(path: name)
        var entries = [Entry(name + "/", mode: 0o040755)]
        for path in try files.subpathsOfDirectory(atPath: root.path(percentEncoded: false)).sorted() {
            let place = root.appending(path: path).path(percentEncoded: false), full = name + "/" + path
            let facts = try files.attributesOfItem(atPath: place)
            let mode = UInt32((facts[.posixPermissions] as? NSNumber)?.uint32Value ?? 0o644)
            switch facts[.type] as? FileAttributeType {
            case .typeDirectory: entries.append(Entry(full + "/", mode: 0o040000 | mode))
            case .typeSymbolicLink: entries.append(.link(full, to: try files.destinationOfSymbolicLink(atPath: place)))
            default: entries.append(Entry(full, try Data(contentsOf: URL(filePath: place)), mode: 0o100000 | mode, isDeflated: isDeflated))
            }
        }
        return entries
    }

    private static func little(_ number: some FixedWidthInteger) -> Data { withUnsafeBytes(of: number.littleEndian) { Data($0) } }

    private static func deflated(_ data: Data) -> Data {
        var stream = z_stream()
        deflateInit2_(&stream, Z_BEST_SPEED, Z_DEFLATED, -MAX_WBITS, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        defer { deflateEnd(&stream) }
        var out = Data(count: Int(deflateBound(&stream, UInt(data.count))))
        let count = out.count
        data.withUnsafeBytes { source in
            out.withUnsafeMutableBytes { target in
                stream.next_in = UnsafeMutablePointer(mutating: source.bindMemory(to: UInt8.self).baseAddress)
                stream.avail_in = UInt32(source.count)
                stream.next_out = target.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = UInt32(count)
                _ = deflate(&stream, Z_FINISH)
            }
        }
        return out.prefix(Int(stream.total_out))
    }
}
