import Foundation
import KeelDomain

/// One line of the log, read from the file.
public struct LogLine: Sendable, Hashable {
    /// In the time of New York with its offset, as it stands there.
    public let time: String
    public let run: String
    /// Counts the lines of a run without a gap; the head of a file has 0.
    public let number: Int
    /// Since the start of the run.
    public let seconds: Double
    public let broker: LogBroker
    public let kind: LogKind
    public let event: String
    /// Keel's own time, when it was not that of the Mac.
    public let keelTime: String?
    public let fields: LogFields

    public subscript(key: String) -> LogValue? { fields[key] }

    /// `nil` for half a line, or for one of a form that nobody knows yet.
    public init?(json: some Collection<UInt8>) {
        guard let object = try? JSONSerialization.jsonObject(with: Data(json)) as? [String: Any],
              let time = object["time"] as? String, let run = object["run"] as? String, let number = object["n"] as? Int,
              let seconds = object["up"] as? Double, let broker = LogBroker(rawValue: object["broker"] as? String ?? ""),
              let kind = LogKind(rawValue: object["kind"] as? String ?? ""), let event = object["event"] as? String else {
            return nil
        }
        self.time = time
        self.run = run
        self.number = number
        self.seconds = seconds
        self.broker = broker
        self.kind = kind
        self.event = event
        keelTime = object["keel"] as? String
        fields = (object["fields"] as? [String: Any]).map(Self.fields) ?? [:]
    }

    /// The order of the fields is lost in reading; here they stand by the alphabet.
    private static func fields(_ object: [String: Any]) -> LogFields {
        LogFields(object.sorted { $0.key < $1.key }.compactMap { key, value in
            Self.value(value).map { .init(key: key, value: $0) }
        })
    }

    private static func value(_ value: Any) -> LogValue? {
        switch value {
        case let text as String:
            return .text(text)
        case let number as NSNumber:
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return .flag(number.boolValue) }
            return CFNumberIsFloatType(number) ? .number(number.doubleValue) : .integer(number.intValue)
        case let list as [Any]:
            return .list(list.compactMap(Self.value))
        case let object as [String: Any]:
            return .fields(fields(object))
        default:
            return nil
        }
    }

    /// Whether the line is about this symbol: the stock, or an option on it.
    public func isAbout(symbol: String) -> Bool {
        let symbol = symbol.uppercased()
        func names(_ value: LogValue) -> Bool {
            if let list = value.list { return list.contains(where: names) }
            guard let text = value.text?.uppercased() else { return false }
            return text == symbol || text.hasSuffix(":" + symbol) || text.hasPrefix(symbol + "-2")
        }
        return ["symbol", "contract", "symbols", "contracts", "of"].contains { fields[$0].map(names) ?? false }
    }
}

/// Reads what `LogWriter` wrote: for tests, and for whoever asks what happened.
///
///     let log = LogReader(rootDirectory: root)
///     log.lines(run: writer.run, order: 17).map(\.event)      // ["opened", "typed", "review", "confirm", "sent", "filled"]
public struct LogReader: Sendable {
    public let folder: URL

    /// `rootDirectory` is Keel's own folder, the one that `LogWriter` was given.
    public init(rootDirectory: URL) {
        folder = rootDirectory.appending(path: "logs", directoryHint: .isDirectory)
    }

    /// The days that have a file, the oldest first: `2026-12-23`.
    public var days: [String] { LogFolder.days(in: folder) }

    /// The lines in the order in which they were written. Half a line is skipped.
    ///
    /// - Parameters:
    ///   - run: Only those of this run.
    ///   - day: Only those in the file of this day.
    public func lines(run: String? = nil, day: String? = nil) -> [LogLine] {
        (day.map { [$0] } ?? days).flatMap { day -> [LogLine] in
            guard let data = try? Data(contentsOf: folder.appending(path: LogFolder.fileName(ofDay: day))) else { return [] }
            return data.split(separator: 0x0A).compactMap { LogLine(json: $0) }
        }.filter { run == nil || $0.run == run }
    }

    public func lines(run: String? = nil, day: String? = nil, kind: LogKind, event: String? = nil) -> [LogLine] {
        lines(run: run, day: day).filter { $0.kind == kind && (event == nil || $0.event == event) }
    }

    public func lines(run: String? = nil, day: String? = nil, symbol: String) -> [LogLine] {
        lines(run: run, day: day).filter { $0.isAbout(symbol: symbol) }
    }

    /// The thread of an order: every line with Keel's number for it, and every line with a number of the broker that one of
    /// those lines names. Keel's numbers begin again with each run, so the run belongs to the question.
    public func lines(run: String, order: Int) -> [LogLine] {
        let all = lines(run: run)
        var numbers: Set<String> = []
        for line in all where line["order"]?.integer == order {
            for key in ["orderId", "permId"] { if let number = line[key]?.plain, number != "0" { numbers.insert(number) } }
        }
        return all.filter { line in
            if let named = line["order"]?.integer { return named == order }
            return ["orderId", "permId"].contains { key in line[key]?.plain.map(numbers.contains) ?? false }
        }
    }
}
