import Darwin
import Foundation
import zlib

/// Reads the `.zip` of a release and unpacks it (`A193`). Keel starts no other program for it (rule 22), and takes less than a zip may hold:
/// one `Keel.app` and nothing beside it, ordinary files, folders and links that stay inside.
package struct PackageArchive {
    package static let appName = "Keel.app"
    static let mostEntries = 20_000
    static let mostBytes: Int64 = 2_000_000_000

    private enum Kind { case folder, file(isProgram: Bool), link }

    private struct Entry {
        let parts: [String]
        let kind: Kind
        let method: UInt16
        let checksum: UInt32
        let packed: Int
        let size: Int
        /// Where the bytes of the entry begin.
        let start: Int
        var path: String { parts.joined(separator: "/") }
    }

    private let data: Data
    private let entries: [Entry]

    /// The size of everything in it, as its list says; `unpack` holds it to that.
    package var unpackedSize: Int64 { entries.reduce(0) { $0 + Int64($1.size) } }

    /// Reads the list of the archive and refuses it as a whole when one entry is not as it has to be. Nothing is written.
    package init(contentsOf file: URL) throws {
        let data = try Data(contentsOf: file, options: .alwaysMapped)
        self.data = data
        entries = try Self.list(of: data)
        try Self.check(entries)
    }

    // MARK: The list

    private static func number16(_ data: Data, _ at: Int) -> UInt16 {
        UInt16(data[data.startIndex + at]) | UInt16(data[data.startIndex + at + 1]) << 8
    }

    private static func number32(_ data: Data, _ at: Int) -> UInt32 {
        UInt32(number16(data, at)) | UInt32(number16(data, at + 2)) << 16
    }

    private static func list(of data: Data) throws -> [Entry] {
        let endLength = 22
        guard data.count >= endLength else { throw UpdateRefusal("not an archive") }
        // The end of the list stands at the very end, before a comment of at most 65,535 bytes, which has to reach the end exactly.
        let earliest = max(0, data.count - endLength - 65_535)
        guard let end = stride(from: data.count - endLength, through: earliest, by: -1).first(where: {
            number32(data, $0) == 0x0605_4b50 && $0 + endLength + Int(number16(data, $0 + 20)) == data.count
        }) else { throw UpdateRefusal("not an archive") }
        let count = Int(number16(data, end + 10))
        let listSize = Int(number32(data, end + 12)), listStart = Int(number32(data, end + 16))
        guard number16(data, end + 4) == 0, number16(data, end + 6) == 0, Int(number16(data, end + 8)) == count,
              count < 0xffff, listStart < 0xffff_ffff, listStart + listSize == end else { throw UpdateRefusal("an archive of another kind") }
        guard count > 0 else { throw UpdateRefusal("an empty archive") }
        guard count <= mostEntries else { throw UpdateRefusal("too many entries") }

        var entries: [Entry] = []
        var spans: [Range<Int>] = []
        var at = listStart
        for _ in 0..<count {
            guard at + 46 <= end, number32(data, at) == 0x0201_4b50 else { throw UpdateRefusal("a broken list") }
            let system = data[data.startIndex + at + 5]
            let flags = number16(data, at + 8), method = number16(data, at + 10)
            let checksum = number32(data, at + 16), packed = number32(data, at + 20), size = number32(data, at + 24)
            let nameLength = Int(number16(data, at + 28))
            let next = at + 46 + nameLength + Int(number16(data, at + 30)) + Int(number16(data, at + 32))
            let mode = number32(data, at + 38) >> 16, local = Int(number32(data, at + 42))
            guard next <= end, packed != 0xffff_ffff, size != 0xffff_ffff else { throw UpdateRefusal("a broken list") }
            guard flags & 0x2041 == 0 else { throw UpdateRefusal("an encrypted entry") }
            guard method == 0 || method == 8 else { throw UpdateRefusal("an unknown packing") }
            let nameBytes = data.subdata(in: data.startIndex + at + 46 ..< data.startIndex + at + 46 + nameLength)

            // The entry itself has to say the same name as the list.
            guard local + 30 <= listStart, number32(data, local) == 0x0403_4b50, number16(data, local + 8) == method,
                  Int(number16(data, local + 26)) == nameLength else { throw UpdateRefusal("a broken entry") }
            let start = local + 30 + nameLength + Int(number16(data, local + 28))
            guard start + Int(packed) <= listStart,
                  data.subdata(in: data.startIndex + local + 30 ..< data.startIndex + local + 30 + nameLength) == nameBytes
            else { throw UpdateRefusal("a broken entry") }
            spans.append(local ..< start + Int(packed))
            at = next

            guard let name = String(data: nameBytes, encoding: .utf8) else { throw UpdateRefusal("a name that is no text") }
            let isFolder = name.hasSuffix("/")
            let parts = try parts(of: isFolder ? String(name.dropLast()) : name)
            // What Finder and ditto put beside the files about them. It is not written, and the seal of the signature knows nothing of it.
            if parts[0] == "__MACOSX" || parts[parts.count - 1].hasPrefix("._") { continue }
            let kind: Kind
            switch system == 3 ? mode & 0o170000 : 0 {
            case 0: kind = isFolder ? .folder : .file(isProgram: false)
            case 0o040000: kind = .folder
            case 0o100000 where !isFolder: kind = .file(isProgram: mode & 0o111 != 0)
            case 0o120000 where !isFolder: kind = .link
            default: throw UpdateRefusal("an entry that is no file, folder or link")
            }
            entries.append(Entry(parts: parts, kind: kind, method: method, checksum: checksum, packed: Int(packed), size: Int(size), start: start))
        }
        guard at == end else { throw UpdateRefusal("a broken list") }
        spans.sort { $0.lowerBound < $1.lowerBound }
        guard zip(spans, spans.dropFirst()).allSatisfy({ $0.upperBound <= $1.lowerBound }) else { throw UpdateRefusal("entries that lie over each other") }
        return entries
    }

    /// The steps of a name. One that begins at the root of the disk, or leads up, is refused with the whole archive.
    private static func parts(of name: String) throws -> [String] {
        guard !name.hasPrefix("/") else { throw UpdateRefusal("an absolute path") }
        let parts = name.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard !parts.contains("..") else { throw UpdateRefusal("a path that leads up") }
        guard parts.allSatisfy({ part in
            !part.isEmpty && part != "." && part.utf8.count <= 255 && !part.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
        }) else { throw UpdateRefusal("a name that cannot be") }
        return parts
    }

    private static func check(_ entries: [Entry]) throws {
        guard !entries.isEmpty else { throw UpdateRefusal("no Keel.app in it") }
        let roots = Set(entries.map { $0.parts[0] })
        guard roots.contains(appName) else { throw UpdateRefusal("no Keel.app in it") }
        guard roots.count == 1 else { throw UpdateRefusal("something beside Keel.app") }
        guard !entries.contains(where: { $0.parts.dropFirst().contains { $0.lowercased().hasSuffix(".app") } }) else {
            throw UpdateRefusal("a second app")
        }
        guard entries.reduce(Int64(0), { $0 + Int64($1.size) }) <= mostBytes else { throw UpdateRefusal("too large when unpacked") }

        // A disk of a Mac may not tell "a" from "A": two names that are one there could exchange a file after it was looked at.
        func key(_ parts: some Sequence<String>) -> String {
            parts.joined(separator: "/").precomposedStringWithCanonicalMapping.lowercased()
        }
        var kinds: [String: Bool] = [:] // whether it is a folder
        for entry in entries {
            let isFolder = if case .folder = entry.kind { true } else { false }
            guard kinds.updateValue(isFolder, forKey: key(entry.parts)) == nil else { throw UpdateRefusal("a name that stands twice") }
        }
        for entry in entries {
            for length in 1..<max(1, entry.parts.count) where kinds[key(entry.parts.prefix(length))] == false {
                throw UpdateRefusal("a file or a link that is used as a folder")
            }
        }
    }

    // MARK: Unpacking

    /// Writes `Keel.app` into `folder`, which has to be there and to be empty. After an error what was written stays for the caller to remove.
    package func unpack(into folder: URL) throws {
        for entry in entries {
            if case .folder = entry.kind { try makeFolder(folder, entry.parts) } else { try makeFolder(folder, entry.parts.dropLast()) }
        }
        var links: [(entry: Entry, target: String)] = []
        for entry in entries {
            try Task.checkCancellation()
            switch entry.kind {
            case .folder: break
            case .link:
                var bytes = Data()
                guard entry.size <= 1_024 else { throw UpdateRefusal("a link that is too long") }
                try inflate(entry) { bytes.append(contentsOf: $0) }
                guard let target = String(data: bytes, encoding: .utf8), !target.isEmpty, !target.contains("\0") else { throw UpdateRefusal("a link that leads nowhere") }
                links.append((entry, target))
            case .file(let isProgram): try write(entry, isProgram: isProgram, to: folder.appending(path: entry.path))
            }
        }
        // The links come last: nothing is ever written through one.
        for link in links {
            try Self.checkTarget(link.target, of: link.entry.parts)
            guard symlink(link.target, folder.appending(path: link.entry.path).path(percentEncoded: false)) == 0 else { throw UpdateRefusal.system("a link") }
        }
        let root = try Self.realPath(folder.appending(path: Self.appName))
        for link in links {
            // A link may lead over others: what counts is where macOS ends up.
            guard let end = try? Self.realPath(folder.appending(path: link.entry.path)), end == root || end.hasPrefix(root + "/") else {
                throw UpdateRefusal("a link that leads out")
            }
        }
    }

    private static func realPath(_ url: URL) throws -> String {
        guard let path = realpath(url.path(percentEncoded: false), nil) else { throw UpdateRefusal.system("a path") }
        defer { free(path) }
        return String(cString: path)
    }

    /// Follows the words of a link from the folder it lies in; it may never leave `Keel.app`, not even on the way.
    private static func checkTarget(_ target: String, of parts: [String]) throws {
        guard !target.hasPrefix("/") else { throw UpdateRefusal("a link that leads out") }
        var depth = parts.count - 1
        for step in target.split(separator: "/") where step != "." {
            depth += step == ".." ? -1 : 1
            guard depth >= 1 else { throw UpdateRefusal("a link that leads out") }
        }
    }

    private func makeFolder(_ folder: URL, _ parts: some Sequence<String>) throws {
        var place = folder
        for part in parts {
            place.append(path: part, directoryHint: .isDirectory)
            guard mkdir(place.path(percentEncoded: false), 0o755) == 0 || errno == EEXIST else { throw UpdateRefusal.system("a folder") }
        }
    }

    private func write(_ entry: Entry, isProgram: Bool, to file: URL) throws {
        let target = open(file.path(percentEncoded: false), O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, isProgram ? 0o755 : 0o644)
        guard target >= 0 else { throw UpdateRefusal.system("a file") }
        defer { close(target) }
        try inflate(entry) { piece in
            var rest = piece
            while !rest.isEmpty {
                let written = Darwin.write(target, rest.baseAddress, rest.count)
                if written < 0 {
                    if errno == EINTR { continue }
                    throw UpdateRefusal.system("a file")
                }
                rest = UnsafeRawBufferPointer(rebasing: rest.dropFirst(written))
            }
        }
    }

    /// Hands out the bytes of an entry in pieces, never more than the list announced, and checks length and checksum at the end.
    private func inflate(_ entry: Entry, _ take: (UnsafeRawBufferPointer) throws -> Void) throws {
        var total = 0
        var sum = crc32(0, nil, 0)
        func hand(_ piece: UnsafeRawBufferPointer) throws {
            total += piece.count
            guard total <= entry.size else { throw UpdateRefusal("an entry that is longer than announced") }
            sum = crc32(sum, piece.bindMemory(to: UInt8.self).baseAddress, UInt32(piece.count))
            if !piece.isEmpty { try take(piece) }
        }
        try data.withUnsafeBytes { (all: UnsafeRawBufferPointer) in
            let packed = UnsafeRawBufferPointer(rebasing: all[entry.start ..< entry.start + entry.packed])
            if entry.method == 0 {
                for begin in stride(from: 0, to: packed.count, by: 1 << 20) {
                    try hand(UnsafeRawBufferPointer(rebasing: packed[begin ..< min(packed.count, begin + 1 << 20)]))
                }
                return
            }
            var stream = z_stream()
            guard inflateInit2_(&stream, -MAX_WBITS, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size)) == Z_OK else { throw UpdateRefusal("cannot unpack") }
            defer { inflateEnd(&stream) }
            stream.next_in = UnsafeMutablePointer(mutating: packed.bindMemory(to: UInt8.self).baseAddress)
            stream.avail_in = UInt32(packed.count)
            let room = UnsafeMutableRawBufferPointer.allocate(byteCount: 1 << 18, alignment: 16)
            defer { room.deallocate() }
            var answer = Z_OK
            while answer != Z_STREAM_END {
                stream.next_out = room.bindMemory(to: UInt8.self).baseAddress
                stream.avail_out = UInt32(room.count)
                answer = zlib.inflate(&stream, Z_NO_FLUSH)
                guard answer == Z_OK || answer == Z_STREAM_END else { throw UpdateRefusal("an entry that cannot be unpacked") }
                let count = room.count - Int(stream.avail_out)
                guard count > 0 || answer == Z_STREAM_END else { throw UpdateRefusal("an entry that cannot be unpacked") }
                try hand(UnsafeRawBufferPointer(rebasing: UnsafeRawBufferPointer(room)[..<count]))
            }
            guard stream.avail_in == 0 else { throw UpdateRefusal("an entry that is longer than announced") }
        }
        guard total == entry.size, sum == UInt(entry.checksum) else { throw UpdateRefusal("an entry whose checksum is wrong") }
    }
}
