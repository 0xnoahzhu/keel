import Foundation

/// The number of a Mac: random, drawn once at the first start and kept, never the serial number. Whoever keeps it hands it in.
public struct MacNumber: Sendable, Hashable, Comparable, Codable, CustomStringConvertible {
    public let value: UInt64

    public init(_ value: UInt64) {
        self.value = value
    }

    public static func random(using generator: inout some RandomNumberGenerator) -> MacNumber {
        MacNumber(generator.next())
    }

    /// Sixteen hexadecimal digits, as in the file.
    public var description: String {
        let digits = String(value, radix: 16)
        return String(repeating: "0", count: 16 - digits.count) + digits
    }

    public static func < (left: MacNumber, right: MacNumber) -> Bool { left.value < right.value }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let text = try container.decode(String.self)
        guard text.utf8.count == 16, let value = UInt64(text, radix: 16) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "No number of a Mac.")
        }
        self.value = value
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// When a thing was changed last, and on which Mac (`PLAN.md` `A50`, point 1).
public struct ChangeStamp: Sendable, Hashable, Comparable, Codable {
    /// Milliseconds since 1970 by the clock of the Mac, or one more than in the stamp it replaced when that clock was behind.
    public let time: Int64
    public let mac: MacNumber

    /// Far more than any clock says, and far enough from the end of the numbers that a later stamp is always possible.
    static let latestTime = Int64.max / 2

    init(time: Int64, mac: MacNumber) {
        self.time = min(max(time, 0), Self.latestTime)
        self.mac = mac
    }

    /// The stamp of a change made now. It is newer than the one it replaces, also when the clock was set back.
    public static func next(after replaced: ChangeStamp?, at now: Date, on mac: MacNumber) -> ChangeStamp {
        let time = milliseconds(now)
        return ChangeStamp(time: replaced.map { max(time, $0.time + 1) } ?? time, mac: mac)
    }

    static func milliseconds(_ date: Date) -> Int64 {
        let exact = date.timeIntervalSince1970 * 1_000
        guard exact.isFinite else { return 0 }
        return Int64(min(max(exact.rounded(), 0), 1e17))
    }

    public var date: Date { Date(timeIntervalSince1970: TimeInterval(time) / 1_000) }

    /// With equal times the larger number of the Mac decides, so that both come to the same result.
    public static func < (left: ChangeStamp, right: ChangeStamp) -> Bool {
        (left.time, left.mac) < (right.time, right.mac)
    }

    private enum CodingKeys: String, CodingKey { case time, mac }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let time = try container.decode(Int64.self, forKey: .time)
        guard (0...Self.latestTime).contains(time) else {
            throw DecodingError.dataCorruptedError(forKey: .time, in: container, debugDescription: "No time of a change.")
        }
        self.init(time: time, mac: try container.decode(MacNumber.self, forKey: .mac))
    }
}

/// What nobody has touched since the first start has no stamp, and is older than everything that has one.
func isOlder(_ left: ChangeStamp?, _ right: ChangeStamp?) -> Bool {
    guard let right else { return false }
    return left.map { $0 < right } ?? true
}

func newest(_ stamps: some Sequence<ChangeStamp?>) -> ChangeStamp? {
    stamps.lazy.compactMap { $0 }.max()
}

/// A value and its last change.
public struct Stamped<Value: Codable & Hashable & Sendable>: Sendable, Hashable, Codable {
    public let value: Value
    public let stamp: ChangeStamp?

    public init(_ value: Value, _ stamp: ChangeStamp? = nil) {
        self.value = value
        self.stamp = stamp
    }

    func changed(to value: Value, at now: Date, on mac: MacNumber) -> Stamped {
        Stamped(value, .next(after: stamp, at: now, on: mac))
    }

    /// The newer one of two versions; which one is asked makes no difference.
    ///
    /// Two versions with the same stamp and another content come from two first starts, or from a Mac that was set back to an
    /// older state. Then the content decides, the same way on both sides; a thing that is there goes before one that is not.
    public func joined(with other: Stamped) -> Stamped {
        if stamp != other.stamp { return isOlder(stamp, other.stamp) ? other : self }
        if value == other.value { return self }
        let (own, others) = (Self.bytes(value), Self.bytes(other.value))
        let nothing = Data("null".utf8)
        if own == nothing || others == nothing { return own == nothing ? other : self }
        return own.lexicographicallyPrecedes(others) ? other : self
    }

    private static func bytes(_ value: Value) -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return (try? encoder.encode(value)) ?? Data()
    }
}

/// A thing of the person that has a key of its own, the same on every Mac.
public protocol PersonThing: Codable, Hashable, Sendable {
    var key: String { get }
    /// Whether both are the same for the person. What Keel looks up by itself is no change.
    func saysTheSame(as other: Self) -> Bool
}

extension PersonThing {
    public func saysTheSame(as other: Self) -> Bool { self == other }
}

/// Things by their keys, each with its stamp. One that was deleted leaves a mark: no value, and the stamp of the deletion.
public struct StampedTable<Thing: PersonThing>: Sendable, Hashable {
    public private(set) var entries: [String: Stamped<Thing?>] = [:]

    public init() {}

    /// Things that Keel brought along and nobody has touched.
    public init(untouched things: [Thing]) {
        for thing in things { entries[thing.key] = Stamped(thing) }
    }

    /// Things and marks of deletions whose stamps are kept somewhere else.
    public init(entries: [String: Stamped<Thing?>]) {
        self.entries = entries
    }

    public subscript(key: String) -> Thing? { entries[key]?.value }

    /// In the order of their keys.
    public var things: [Thing] {
        entries.sorted { $0.key < $1.key }.compactMap(\.value.value)
    }

    /// Nothing changes, the stamp neither, when the same thing is there already.
    public mutating func put(_ thing: Thing, at now: Date, on mac: MacNumber) {
        let old = entries[thing.key]
        if let known = old?.value, known.saysTheSame(as: thing) { return }
        entries[thing.key] = (old ?? Stamped(nil)).changed(to: thing, at: now, on: mac)
    }

    public mutating func remove(_ key: String, at now: Date, on mac: MacNumber) {
        guard let old = entries[key], old.value != nil else { return }
        entries[key] = old.changed(to: nil, at: now, on: mac)
    }

    /// `things` are all there are now: what is missing among them was deleted.
    mutating func replace(with things: [Thing], at now: Date, on mac: MacNumber) {
        for thing in things { put(thing, at: now, on: mac) }
        for key in Set(entries.keys).subtracting(things.map(\.key)) { remove(key, at: now, on: mac) }
    }

    public func joined(with other: StampedTable) -> StampedTable {
        StampedTable(entries: entries.merging(other.entries) { $0.joined(with: $1) })
    }

    func withoutMarks(before limit: ChangeStamp) -> StampedTable {
        StampedTable(entries: entries.filter { $0.value.value != nil || !isOlder($0.value.stamp, limit) })
    }
}
