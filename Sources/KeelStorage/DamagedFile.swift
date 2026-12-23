import Darwin
import Foundation
import KeelDomain

/// What Keel found when it read a file of its own and could not take it as it was (`PLAN.md` `A36`).
public struct KeptFileNotice: Sendable, Hashable {
    public enum Finding: Sendable, Hashable {
        /// What could be read is in use. The file as it was stands beside it under this name.
        case damaged(copyPath: String)
        /// A newer Keel wrote it: it is left alone, and nothing is saved in it.
        case newerVersion
        /// The disk does not give it: it is left alone, and nothing is saved in it.
        case unreadable
    }

    public let fileName: String
    public let finding: Finding

    public init(fileName: String, finding: Finding) {
        self.fileName = fileName
        self.finding = finding
    }
}

extension DiskStore {
    /// Reads a file that only Keel has. A damaged one is put aside, and what can be read of it is kept: `defaults` stands in
    /// for the rest, and for everything when `takesParts` is off. A file of a newer version, or one that the disk does not give, is left as
    /// it is, and not written again.
    public func readKept<T: Codable & Sendable>(
        _ type: T.Type,
        at url: URL,
        defaults: T,
        newestVersion: Int? = nil,
        takesParts: Bool = true
    ) throws(StorageError) -> T? {
        let data: Data
        do {
            guard let found = try readData(at: url) else { return nil }
            data = found
        } catch {
            // Whatever the reason, also a link that leads out of the folder: Keel starts with what the other files say.
            leaveAlone(url, because: .unreadable)
            return nil
        }
        let decoder = Self.makeJSONDecoder()
        if let newestVersion,
           let version = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["schemaVersion"] as? Int,
           version > newestVersion {
            leaveAlone(url, because: .newerVersion)
            return (try? decoder.decode(T.self, from: data)) ?? (takesParts ? DamagedJSON.readable(T.self, in: data, defaults: defaults) : defaults)
        }
        if let whole = try? decoder.decode(T.self, from: data) { return whole }
        let readable = takesParts ? DamagedJSON.readable(T.self, in: data, defaults: defaults) : defaults
        try replaceDamaged(url) { () throws(StorageError) in try writeJSON(readable, to: url) }
        return readable
    }

    /// The same for a file with one record on each line: a line that cannot be read costs that line.
    /// `companion` is a file that says how complete this one is: it is written before the file without the lines is.
    public func readKeptLines<T: Codable & Sendable, Companion: Codable & Sendable>(
        _ type: T.Type,
        at url: URL,
        replacingWithLostLines companion: (url: URL, value: Companion)
    ) throws(StorageError) -> (records: [T], isWhole: Bool) {
        let data: Data
        do {
            guard let found = try readData(at: url) else { return ([], true) }
            data = found
        } catch {
            // Whatever the reason, also a link that leads out of the folder: Keel starts with what the other files say.
            leaveAlone(url, because: .unreadable)
            filesLeftAlone.insert(companion.url.standardizedFileURL.path(percentEncoded: false))
            return ([], false)
        }
        let decoder = Self.makeJSONDecoder()
        var records: [T] = []
        var isWhole = true
        for line in data.split(whereSeparator: { $0 == 0x0A || $0 == 0x0D }) where !line.allSatisfy({ $0 == 0x20 || $0 == 0x09 }) {
            if let record = try? decoder.decode(T.self, from: Data(line)) {
                records.append(record)
            } else {
                isWhole = false
            }
        }
        if !isWhole {
            try replaceDamaged(url) { () throws(StorageError) in
                try writeJSON(companion.value, to: companion.url)
                try writeJSONLines(records, to: url)
            }
        }
        return (records, isWhole)
    }

    /// Whether the file holds a plain list, as the first versions wrote some of them.
    func holdsPlainList(at url: URL) -> Bool {
        let data = (try? readData(at: url)) ?? nil
        return data?.first { !($0 == 0x20 || (0x09...0x0D).contains($0)) } == UInt8(ascii: "[")
    }

    /// From here on Keel does not write this file, as long as it is there.
    func leaveAlone(_ url: URL, because finding: KeptFileNotice.Finding) {
        guard filesLeftAlone.insert(url.standardizedFileURL.path(percentEncoded: false)).inserted else { return }
        keptFileNotices.append(KeptFileNotice(fileName: url.lastPathComponent, finding: finding))
        log.write(.data, "left-alone", ["file": nameInLog(url), "why": String(describing: finding)])
    }

    func isLeftAlone(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path(percentEncoded: false)
        guard filesLeftAlone.contains(path) else { return false }
        if FileManager.default.fileExists(atPath: path) { return true }
        filesLeftAlone.remove(path)
        return false
    }

    /// What was found since the last call.
    public func takeKeptFileNotices() -> [KeptFileNotice] {
        defer { keptFileNotices = [] }
        return keptFileNotices
    }

    /// Puts the file aside and writes what could be read of it. When either fails, the file stays, and is not written again.
    private func replaceDamaged(_ url: URL, by write: () throws(StorageError) -> Void) throws(StorageError) {
        guard !isLeftAlone(url) else { return }
        filesReadInPart.insert(url.standardizedFileURL.path(percentEncoded: false))
        guard let copy = setAside(url) else {
            leaveAlone(url, because: .unreadable)
            return
        }
        keptFileNotices.append(KeptFileNotice(fileName: url.lastPathComponent, finding: .damaged(copyPath: copy)))
        log.write(.data, "damaged", ["file": nameInLog(url), "putAside": copy])
        do {
            try write()
        } catch {
            guard case .ioFailure = error else { throw error }
            log.write(.data, "left-alone", ["file": nameInLog(url), "why": "what could be read of it was not written"])
            filesLeftAlone.insert(url.standardizedFileURL.path(percentEncoded: false))
        }
    }

    /// Gives the file a second name with the real date in it, whatever day Keel simulates, beside the first; its path from the folder of Keel comes back.
    private func setAside(_ url: URL) -> String? {
        let stamp = Self.dateInName(SystemClock().now)
        let fm = FileManager.default
        for attempt in 1...99 {
            let name = "\(url.lastPathComponent).damaged-\(stamp)" + (attempt == 1 ? "" : "-\(attempt)")
            let copy = url.deletingLastPathComponent().appendingPathComponent(name, isDirectory: false)
            guard !fm.fileExists(atPath: copy.path(percentEncoded: false)) else { continue }
            let isLinked = Darwin.link(url.path(percentEncoded: false), copy.path(percentEncoded: false)) == 0
            // A disk without second names gets a copy.
            guard isLinked || (try? fm.copyItem(at: url, to: copy)) != nil else { return nil }
            let root = rootDirectory.path(percentEncoded: false)
            let path = copy.standardizedFileURL.path(percentEncoded: false)
            return path.hasPrefix(root) ? String(path.dropFirst(root.count)).trimmingCharacters(in: ["/"]) : name
        }
        return nil
    }

    static func dateInName(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        return String(
            format: "%04d-%02d-%02d-%02d%02d%02d",
            c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0, c.second ?? 0
        )
    }
}

/// Takes out of a damaged file of Keel what still can be read.
enum DamagedJSON {
    static func readable<T: Codable>(_ type: T.Type, in data: Data, defaults: T) -> T {
        let decoder = DiskStore.makeJSONDecoder()
        guard let encoded = try? DiskStore.makeJSONEncoder(prettyPrinted: false).encode(defaults),
              let base = try? JSONSerialization.jsonObject(with: encoded),
              let found = (try? JSONSerialization.jsonObject(with: data)) ?? pieces(of: data, isList: base is [Any]) else { return defaults }
        func decoded(_ value: Any) -> T? {
            guard JSONSerialization.isValidJSONObject(value), let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
            return try? decoder.decode(T.self, from: data)
        }
        return salvage(found, over: base, fits: { decoded($0) != nil }).flatMap(decoded) ?? defaults
    }

    /// The parts of `value` that fit into the place of `base`. The members of an object are taken one by one; an element of a
    /// list is taken whole or not at all, so that nobody finds an alert or a list that is not the one they made.
    private static func salvage(_ value: Any, over base: Any?, fits: (Any) -> Bool) -> Any? {
        if fits(value) { return value }
        if let list = value as? [Any] {
            let kept = list.filter { fits([$0]) }
            return !kept.isEmpty && fits(kept) ? kept : base
        }
        guard let object = value as? [String: Any] else { return base }
        var result = base as? [String: Any] ?? [:]
        guard fits(result) else { return base }
        for (key, member) in object.sorted(by: { $0.key < $1.key }) {
            let sofar = result
            func with(_ replacement: Any) -> [String: Any] {
                var next = sofar
                next[key] = replacement
                return next
            }
            guard let kept = salvage(member, over: sofar[key], fits: { fits(with($0)) }) else { continue }
            result[key] = kept
        }
        return result
    }

    /// Reads a file that is no JSON any more by the way Keel writes it: every member and every element begins on a line of its
    /// own, two spaces further in than what it belongs to.
    private static func pieces(of data: Data, isList: Bool) -> Any? {
        let lines = data.split(separator: 0x0A, omittingEmptySubsequences: true)[...]
        return isList ? elements(of: lines, indent: 2) : members(of: lines, indent: 2)
    }

    private typealias Lines = ArraySlice<Data>

    private static func groups(of lines: Lines, indent: Int) -> [Lines] {
        let starts = lines.indices.filter { index in
            let spaces = lines[index].prefix { $0 == 0x20 }.count
            guard spaces == indent, let first = lines[index].dropFirst(spaces).first else { return false }
            return first != UInt8(ascii: "}") && first != UInt8(ascii: "]")
        }
        return starts.enumerated().map { place, start in
            lines[start..<(place + 1 < starts.count ? starts[place + 1] : lines.endIndex)]
        }
    }

    private static func elements(of lines: Lines, indent: Int) -> [Any] {
        groups(of: lines, indent: indent).compactMap { group in
            (parse(group, between: "[", and: "]", indent: indent) as? [Any])?.first
        }
    }

    private static func members(of lines: Lines, indent: Int) -> [String: Any] {
        var result: [String: Any] = [:]
        for group in groups(of: lines, indent: indent) {
            if let member = parse(group, between: "{", and: "}", indent: indent) as? [String: Any] {
                result.merge(member) { first, _ in first }
                continue
            }
            // Something inside it is damaged: the rest of its members or elements may be whole.
            guard let first = group.first,
                  let head = String(validating: first.dropFirst(indent), as: UTF8.self),
                  head.hasPrefix("\""), let end = head.range(of: "\" : ") else { continue }
            let key = String(head[head.index(after: head.startIndex)..<end.lowerBound])
            switch head[end.upperBound...] {
            case "{": result[key] = members(of: group.dropFirst(), indent: indent + 2)
            case "[": result[key] = elements(of: group.dropFirst(), indent: indent + 2)
            default: continue
            }
        }
        return result
    }

    private static func parse(_ lines: Lines, between open: String, and close: String, indent: Int) -> Any? {
        // The bracket that closes what the piece belongs to stands further out.
        var own = lines
        while let last = own.last, own.count > 1, last.prefix(while: { $0 == 0x20 }).count < indent { own = own.dropLast() }
        guard var text = String(validating: Data(own.joined(separator: [0x0A])), as: UTF8.self) else { return nil }
        while let last = text.last, last.isWhitespace || last == "," { text.removeLast() }
        return try? JSONSerialization.jsonObject(with: Data((open + text + close).utf8))
    }
}
