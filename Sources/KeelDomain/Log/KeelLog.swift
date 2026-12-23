import Foundation

/// What a line is about. `docs/dev/LOG.md` has the events and the fields of each kind.
public enum LogKind: String, Sendable, Hashable, CaseIterable {
    /// The start and its parts, quit, sleep, lock, screens, memory and processor.
    case app
    /// A click, a key, a shortcut.
    case press
    /// What came of it: done, refused and why, opened what.
    case `do`
    /// What stands on the screen: page, symbol, tab, interval, filter, sheet.
    case view
    /// A call of the broker or an event from it, the same for every broker.
    case broker
    /// The thread of one order, from the opening of the window to the last fill.
    case order
    /// What Keel holds and shows at a moment.
    case state
    case alert
    /// Files and databases: read, written, damaged, imported, undone.
    case data
    /// What cannot be, and each error the person is not told about.
    case fault
    /// A message from IB Gateway.
    case `in`
    /// A message to IB Gateway.
    case out
    /// A question to IBKR from the place that asked to its answer.
    case question
    /// A market data line: opened, closed, taken away.
    case line
    /// The connection to IB Gateway.
    case gateway
    /// An error or a notice of IBKR, and what Keel made of it.
    case error
    /// The person noted a problem.
    case mark
    /// The log about itself: the head of a file, a clock that was set, lines that are missing.
    case log

    /// Whether the caller writes the line itself, before it goes on, because a crash often follows it at once.
    public var isWrittenAtOnce: Bool {
        switch self {
        case .press, .do, .order, .fault, .mark: true
        default: false
        }
    }

    /// Whether every line of this kind is needed, however many there are.
    var isNeverLeftOut: Bool {
        switch self {
        case .order, .in, .out, .mark, .log: true
        default: false
        }
    }
}

/// The broker that Keel talks to at the moment.
public enum LogBroker: String, Sendable, Hashable {
    case none
    case simulated
    case paper
    case live
}

/// What must never stand in the log and cannot be recognized by itself.
public enum LogPrivate: Sendable, Hashable {
    /// The number of an account. An invented one stands for it.
    case account(String)
    /// The address or the name of the Gateway. `gateway` stands for it.
    case gateway(String)
}

/// One line on its way to the writer.
public struct LogEntry: Sendable, Hashable {
    public enum Way: Sendable, Hashable {
        /// Written, at most so many times a minute; the others are counted.
        case written(atMostPerMinute: Int?)
        /// Written only when the fields differ from those before; the others are counted.
        case whenChanged
        /// Counted: one line for each minute with the number, the first and the last.
        case counted
    }

    public let kind: LogKind
    public let event: String
    /// What is counted or compared together, for example a contract. A line that is always written has none.
    public let subject: String?
    public let fields: LogFields
    public let way: Way
    public let isWrittenAtOnce: Bool

    public init(kind: LogKind, event: String, subject: String?, fields: LogFields, way: Way, isWrittenAtOnce: Bool) {
        self.kind = kind
        self.event = event
        self.subject = subject
        self.fields = fields
        self.way = way
        self.isWrittenAtOnce = isWrittenAtOnce
    }

    /// Lines a minute with the same kind, event and subject. More than that is a loop, and it would drive out the other days.
    public static let usualLimitPerMinute = 1_000

    public var limitPerMinute: Int? {
        switch way {
        case .written(let limit?): limit
        case .written(nil), .whenChanged: kind.isNeverLeftOut ? nil : Self.usualLimitPerMinute
        case .counted: nil
        }
    }
}

/// Where the lines go: `LogWriter` in `KeelStorage`, or something that a test makes.
public protocol LogSink: AnyObject, Sendable {
    func take(_ entry: LogEntry)
    func learn(_ secret: LogPrivate)
    func cleaned(_ text: String) -> String
    func setBroker(_ broker: LogBroker)
    func setKeelClock(_ clock: (any KeelClock)?)
    func nextNumber() -> Int
}

/// The log as everybody sees it: one call that returns at once and never fails. It is handed in from outside; where nobody
/// hands one in it is `silent`, and then not even the fields are made.
///
///     log.write(.view, "page", ["page": "trade"])
public struct KeelLog: Sendable {
    public static let silent = KeelLog(sink: nil)

    private let sink: (any LogSink)?

    public init(sink: (any LogSink)?) {
        self.sink = sink
    }

    public var isSilent: Bool { sink == nil }

    /// Writes a line.
    ///
    /// - Parameters:
    ///   - atOnce: Whether the caller writes it itself, so that it is there even when Keel ends in the next moment.
    ///     Without a value the kind decides. An order's message needs `true`: its line stands before its bytes leave.
    ///   - atMostPerMinute: How many lines of this kind, event and subject a minute may have. The others are counted, and a
    ///     line says how many there were.
    ///   - subject: What the limit counts together.
    public func write(
        _ kind: LogKind,
        _ event: String,
        _ fields: @autoclosure () -> LogFields = [:],
        atOnce: Bool? = nil,
        atMostPerMinute: Int? = nil,
        per subject: String? = nil
    ) {
        sink?.take(LogEntry(
            kind: kind, event: event, subject: subject, fields: fields(),
            way: .written(atMostPerMinute: atMostPerMinute), isWrittenAtOnce: atOnce ?? kind.isWrittenAtOnce
        ))
    }

    /// Counts instead of writing: prices, books, prints, profit and loss. Each minute has one line for each `subject`, with
    /// the number of times, the first fields and the last ones.
    public func count(_ kind: LogKind, _ event: String, of subject: String, _ fields: @autoclosure () -> LogFields = [:]) {
        sink?.take(LogEntry(
            kind: kind, event: event, subject: subject, fields: fields(), way: .counted, isWrittenAtOnce: false
        ))
    }

    /// Writes a line only when it says something else than the last one of this `subject`: a value of the account that is
    /// sent again and again, the reason why an alert is not measured. The next line that is written says how many were not.
    public func writeWhenChanged(
        _ kind: LogKind, _ event: String, of subject: String, _ fields: @autoclosure () -> LogFields
    ) {
        sink?.take(LogEntry(
            kind: kind, event: event, subject: subject, fields: fields(), way: .whenChanged,
            isWrittenAtOnce: kind.isWrittenAtOnce
        ))
    }

    /// Says what must not stand in the log, as soon as it is known. The log recognizes most account numbers by itself.
    public func learn(_ secret: LogPrivate) {
        sink?.learn(secret)
    }

    /// A text as the log would write it, for whoever keeps a file of its own. Silent, it gives nothing back but a dash.
    public func cleaned(_ text: String) -> String {
        sink?.cleaned(text) ?? "-"
    }

    /// The broker that every line from now on names.
    public func setBroker(_ broker: LogBroker) {
        sink?.setBroker(broker)
    }

    /// Keel's own clock. A line has its time too when it differs from the clock of the Mac by more than a second. The clock
    /// is asked in every call, so it must not use the log itself.
    public func setKeelClock(_ clock: (any KeelClock)?) {
        sink?.setKeelClock(clock)
    }

    /// A number that this run has not given before: for the thread of an order (`order`), or for a question (`question`).
    public func nextNumber() -> Int {
        sink?.nextNumber() ?? 0
    }
}
