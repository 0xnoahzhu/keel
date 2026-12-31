import CryptoKit
import Foundation

/// The kinds of things in the file.
public enum PersonKind: String, Sendable, Hashable, CaseIterable {
    case lists, listSymbols, alerts, lockStocks, settings, riskPerTrade, history, fills
}

/// An imported activity statement with its lines, as the store of the trade history keeps it. The file only carries it: which
/// of the lines are the trades, and which stand in two statements, that store works out.
public struct RecordedStatement: PersonThing {
    public let account: AccountNumber
    public let firstDay: TradeDate
    public let lastDay: TradeDate
    /// When IBKR made it, to the second.
    public let generatedAt: Date?
    public let trades: [RecordedTrade]
    /// The trades that the statement takes back.
    public let cancelled: [RecordedTrade]
    /// In percent, where the statement says it (`A61`).
    public let rateOfReturn: Decimal?
    /// Dividends, withholding tax and payments in lieu (`A238`); `nil` when imported before this step.
    public let dividends: [RecordedDividend]?

    public init(
        account: AccountNumber, period: ClosedRange<TradeDate>, generatedAt: Date?, trades: [RecordedTrade], cancelled: [RecordedTrade] = [],
        rateOfReturn: Decimal? = nil, dividends: [RecordedDividend]? = nil
    ) {
        self.account = account
        firstDay = period.lowerBound
        lastDay = period.upperBound
        self.generatedAt = generatedAt.map(wholeSeconds)
        self.trades = trades
        self.cancelled = cancelled
        self.rateOfReturn = rateOfReturn
        self.dividends = dividends
    }

    /// The same statement has the same one on every Mac.
    public var key: String {
        let made = generatedAt.map { String(Int64($0.timeIntervalSince1970)) } ?? "-"
        return "\(account.text)|\(firstDay.yyyymmdd)|\(lastDay.yyyymmdd)|\(made)"
    }

    var isWhole: Bool {
        firstDay <= lastDay && (trades + cancelled).allSatisfy { $0.account == account }
            && (dividends ?? []).allSatisfy { $0.account == account }
    }
}

private func wholeSeconds(_ date: Date) -> Date {
    let seconds = date.timeIntervalSince1970
    return Date(timeIntervalSince1970: seconds.isFinite ? min(max(seconds.rounded(.down), -1e11), 1e11) : 0)
}

/// Why a file is refused as a whole.
public enum MacFileError: Error, Sendable, Hashable {
    /// No file of Keel.
    case notKeel
    /// One of Keel, but cut off, broken, or not as Keel wrote it (its check sum is another one).
    case damaged
    /// Written by a later Keel in a form that this one does not know.
    case newerForm(Int)
}

/// The file that goes from one Mac to another (`PLAN.md` `A50`, point 3): one JSON document. It holds account numbers and trades.
public struct MacFile: Sendable, Hashable {
    /// The number of the form. It goes up when something that is there changes its meaning, or when a thing gets a field that an
    /// older Keel must not lose. A new setting or an optional top-level field (such as `fills` in `A247`) needs no new number:
    /// an older Keel leaves out what it does not know and reads everything else unchanged.
    public static let form = 1
    static let mark = "app.nevorix.keel.file"

    public let keelVersion: String
    public let macName: String
    public let mac: MacNumber
    /// To the second.
    public let savedAt: Date
    public let state: PersonState
    /// The imported statements. One that was removed has left a mark here, as everything else.
    public let history: StampedTable<RecordedStatement>
    /// Every kept fill of every account, including those covered by a statement (`A247`).
    /// Absent in files written by Keel 0.0.7 or earlier, which means "says nothing about fills" and deletes nothing on import.
    public let fills: [KeptFill]
    /// How many things in the file could not be read, because they are broken or from a later Keel. The rest is good.
    public let leftOut: [PersonKind: Int]

    public init(
        keelVersion: String, macName: String, mac: MacNumber, savedAt: Date, state: PersonState,
        history: StampedTable<RecordedStatement> = StampedTable(),
        fills: [KeptFill] = []
    ) {
        self.keelVersion = keelVersion
        self.macName = macName
        self.mac = mac
        self.savedAt = wholeSeconds(savedAt)
        self.state = state
        self.history = history
        self.fills = Self.canonicalFills(fills)
        leftOut = [:]
    }

    private static func canonicalFills(_ raw: [KeptFill]) -> [KeptFill] {
        var byKey: [String: KeptFill] = [:]
        for fill in raw where fill.isWhole {
            byKey[fill.key] = byKey[fill.key].map { $0.joined(with: fill) } ?? fill
        }
        return byKey.values.sorted { ($0.account, $0.fillId) < ($1.account, $1.fillId) }
    }

    // MARK: - Writing

    public func encoded() throws -> Data {
        let encoder = JSONEncoder()
        // In this order the mark stands at the very beginning, where a file that was cut off still has it.
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .secondsSince1970
        return Self.sealed(try encoder.encode(Document(self)))
    }

    // MARK: - The check sum

    /// Sixty-four zeros stand in its place while it is counted. In the order of the keys it comes right behind the mark.
    private static let emptyCheck = String(repeating: "0", count: 64)
    private static let checkField = Data("\"check\":\"".utf8)

    /// Where the digits of the check sum stand.
    private static func placeOfCheck(in document: Data) -> Range<Data.Index>? {
        guard let field = document.prefix(200).range(of: checkField),
              let end = document.index(field.upperBound, offsetBy: 64, limitedBy: document.endIndex) else { return nil }
        return field.upperBound..<end
    }

    /// The document with the check sum of what it says, so that a single changed digit is noticed although the rest is still JSON.
    static func sealed(_ document: Data) -> Data {
        guard let place = placeOfCheck(in: document) else { return document }
        var result = document
        result.replaceSubrange(place, with: Data(emptyCheck.utf8))
        let sum = SHA256.hash(data: result).map { byte in
            let digits = String(byte, radix: 16)
            return digits.count == 1 ? "0" + digits : digits
        }.joined()
        result.replaceSubrange(place, with: Data(sum.utf8))
        return result
    }

    private struct Document: Encodable {
        let app = MacFile.mark
        let check = MacFile.emptyCheck
        let form = MacFile.form
        let keel: String
        let mac: Mac
        let savedAt: Date
        let content: PersonState
        let history: [String: Stamped<RecordedStatement?>]
        let fills: [String: KeptFill]?

        init(_ file: MacFile) {
            keel = file.keelVersion
            mac = Mac(name: file.macName, number: file.mac)
            savedAt = file.savedAt
            content = file.state
            history = file.history.entries
            fills = file.fills.isEmpty ? nil : Dictionary(uniqueKeysWithValues: file.fills.map { ($0.key, $0) })
        }
    }

    private struct Mac: Codable {
        let name: String
        let number: MacNumber
    }

    // MARK: - Reading

    public static func read(_ data: Data) throws(MacFileError) -> MacFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let cover = try? decoder.decode(Cover.self, from: data) else {
            throw data.prefix(200).range(of: Data(mark.utf8)) == nil ? .notKeel : .damaged
        }
        guard cover.app == mark else { throw .notKeel }
        guard let form = cover.form, form > 0 else { throw .damaged }
        guard form <= Self.form else { throw .newerForm(form) }
        guard placeOfCheck(in: data) != nil, sealed(data) == data else { throw .damaged }
        guard let content = try? decoder.decode(Content.self, from: data) else { throw .damaged }
        return content.file
    }

    /// What every form has.
    private struct Cover: Decodable {
        let app: String?
        let form: Int?

        private enum CodingKeys: String, CodingKey { case app, form }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            app = try? container.decode(String.self, forKey: .app)
            form = try? container.decode(Int.self, forKey: .form)
        }
    }

    private struct Content: Decodable {
        let file: MacFile

        private enum CodingKeys: String, CodingKey { case keel, mac, savedAt, content, history, fills }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            let mac = try container.decode(Mac.self, forKey: .mac)
            var (state, leftOut) = try PersonState.read(from: container.superDecoder(forKey: .content))
            let history = try StampedTable<RecordedStatement>.read(from: container.superDecoder(forKey: .history)) { $0.isWhole }
            if history.leftOut > 0 { leftOut[.history] = history.leftOut }
            var fills: [KeptFill] = []
            if container.contains(.fills) {
                let readFills = try readEach(KeptFill.self, from: container.superDecoder(forKey: .fills)) { key, fill in
                    fill.key == key && fill.isWhole
                }
                if readFills.leftOut > 0 { leftOut[.fills] = readFills.leftOut }
                fills = MacFile.canonicalFills(Array(readFills.values.values))
            }
            file = MacFile(
                keelVersion: try container.decode(String.self, forKey: .keel), macName: mac.name, mac: mac.number,
                savedAt: try container.decode(Date.self, forKey: .savedAt), state: state, history: history.table,
                fills: fills, leftOut: leftOut
            )
        }
    }

    private init(
        keelVersion: String, macName: String, mac: MacNumber, savedAt: Date, state: PersonState,
        history: StampedTable<RecordedStatement>, fills: [KeptFill], leftOut: [PersonKind: Int]
    ) {
        self.keelVersion = keelVersion
        self.macName = macName
        self.mac = mac
        self.savedAt = wholeSeconds(savedAt)
        self.state = state
        self.history = history
        self.fills = fills
        self.leftOut = leftOut
    }
}

// MARK: - The state in a file

private struct Name: CodingKey {
    let stringValue: String
    var intValue: Int? { nil }
    init(stringValue: String) { self.stringValue = stringValue }
    init?(intValue: Int) { nil }
}

/// Reads what is good and counts the rest: one thing that a later Keel knows and this one does not is no reason to refuse all others.
private func readEach<Value: Decodable>(
    _ type: Value.Type, from decoder: any Decoder, isGood: (String, Value) -> Bool
) throws -> (values: [String: Value], leftOut: Int) {
    let container = try decoder.container(keyedBy: Name.self)
    var values: [String: Value] = [:]
    var leftOut = 0
    for name in container.allKeys {
        if let value = try? container.decode(Value.self, forKey: name), isGood(name.stringValue, value) {
            values[name.stringValue] = value
        } else {
            leftOut += 1
        }
    }
    return (values, leftOut)
}

extension StampedTable: Codable {
    static func read(from decoder: any Decoder, isGood: (Thing) -> Bool) throws -> (table: StampedTable, leftOut: Int) {
        let (values, leftOut) = try readEach(Stamped<Thing?>.self, from: decoder) { key, entry in
            guard let thing = entry.value else { return entry.stamp != nil }
            return thing.key == key && isGood(thing)
        }
        return (StampedTable(entries: values), leftOut)
    }

    public init(from decoder: any Decoder) throws {
        self = try Self.read(from: decoder) { _ in true }.table
    }

    public func encode(to encoder: any Encoder) throws {
        try entries.encode(to: encoder)
    }
}

extension ListRecord: Codable {
    private enum CodingKeys: String, CodingKey { case head, order, sorting, symbols, deletion }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            head: try container.decode(Stamped<ListHead>.self, forKey: .head),
            order: try container.decode(Stamped<[String]>.self, forKey: .order),
            sorting: try container.decode(Stamped<ListSorting?>.self, forKey: .sorting),
            symbols: [:],
            deletion: try container.decodeIfPresent(ChangeStamp.self, forKey: .deletion)
        )
        let read = try readEach(Stamped<Bool>.self, from: container.superDecoder(forKey: .symbols)) { symbol, isIn in
            (try? Contract.normalizeUSSymbol(symbol)) == symbol && (isIn.value || isIn.stamp != nil)
        }
        symbols = read.values
        unreadableSymbols = read.leftOut
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(head, forKey: .head)
        try container.encode(order, forKey: .order)
        try container.encode(sorting, forKey: .sorting)
        try container.encode(symbols, forKey: .symbols)
        try container.encodeIfPresent(deletion, forKey: .deletion)
    }
}

extension PersonState: Codable {
    private enum CodingKeys: String, CodingKey { case lists, listOrder, alerts, lockStocks, lockOrder, settings, riskPerTrade }

    static func read(from decoder: any Decoder) throws -> (state: PersonState, leftOut: [PersonKind: Int]) {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        var state = PersonState()
        var leftOut: [PersonKind: Int] = [:]

        let lists = try readEach(ListRecord.self, from: container.superDecoder(forKey: .lists)) { id, _ in !id.isEmpty }
        state.lists = lists.values
        leftOut[.lists] = lists.leftOut
        for id in lists.values.keys {
            leftOut[.listSymbols, default: 0] += state.lists[id]?.unreadableSymbols ?? 0
            state.lists[id]?.unreadableSymbols = 0
        }
        state.listOrder = try container.decode(Stamped<[String]>.self, forKey: .listOrder)

        (state.alerts, leftOut[.alerts]) = try StampedTable.read(from: container.superDecoder(forKey: .alerts)) { $0.isWhole }
        (state.lockStocks, leftOut[.lockStocks]) = try StampedTable.read(from: container.superDecoder(forKey: .lockStocks)) {
            (try? Contract.normalizeUSSymbol($0.symbol)) == $0.symbol
        }
        state.lockOrder = try container.decode(Stamped<[String]>.self, forKey: .lockOrder)

        let settings = try readEach(Stamped<SettingValue>.self, from: container.superDecoder(forKey: .settings)) { name, setting in
            PersonSetting.retiredNames.contains(name) || (PersonSetting(rawValue: name)?.accepts(setting.value) ?? false)
        }
        for (name, setting) in settings.values { PersonSetting(rawValue: name).map { state.settings[$0] = setting } }
        leftOut[.settings] = settings.leftOut
        (state.riskPerTrade, leftOut[.riskPerTrade]) = try StampedTable.read(from: container.superDecoder(forKey: .riskPerTrade)) { $0.isWhole }
        return (state, leftOut.filter { $0.value > 0 })
    }

    public init(from decoder: any Decoder) throws {
        self = try Self.read(from: decoder).state
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(lists, forKey: .lists)
        try container.encode(listOrder, forKey: .listOrder)
        try container.encode(alerts, forKey: .alerts)
        try container.encode(lockStocks, forKey: .lockStocks)
        try container.encode(lockOrder, forKey: .lockOrder)
        try container.encode(Dictionary(uniqueKeysWithValues: settings.map { ($0.key.rawValue, $0.value) }), forKey: .settings)
        try container.encode(riskPerTrade, forKey: .riskPerTrade)
    }
}
