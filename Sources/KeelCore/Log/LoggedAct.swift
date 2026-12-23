import Foundation
import KeelDomain

/// One thing that a person or Keel does, for the log: a line of the kind `do` when it is over, with its subject and with `done`,
/// or `refused` and why. It stands at the head of a function:
///
///     let act = LoggedAct(log, "remove-symbol", ["symbol": symbol]); defer { act.end() }
///     guard isOpen else { return act.no("isOpen") }
///
/// A function that hands an error on is refused until it says that it came to its end:
///
///     let act = LoggedAct(log, "set-theme", ["theme": name], canThrow: true); defer { act.end() }
///     try await …
///     act.done()
///
/// A click without such a line behind it did nothing.
@MainActor
final class LoggedAct {
    /// A key that is held down repeats itself; more than this a minute says nothing new.
    static let limitPerMinute = 120

    private let log: KeelLog
    private let name: String
    private let fields: LogFields
    private var why: String?
    private var isRefused = false
    /// An error can still end it before `done()`.
    private var isUnderWay: Bool

    init(_ log: KeelLog, _ name: String, _ fields: @autoclosure () -> LogFields = [:], canThrow: Bool = false) {
        isUnderWay = canThrow
        self.log = log
        self.name = name
        self.fields = log.isSilent ? [:] : fields()
    }

    /// It did not come to it. `why` is the condition that was not met.
    @discardableResult
    func no(_ why: String? = nil) -> Bool {
        isRefused = true
        isUnderWay = false
        self.why = self.why ?? why
        return false
    }

    /// It came to its end without an error.
    func done() { isUnderWay = false }

    /// What another function answered is the answer of this one.
    func said(_ result: Bool) -> Bool {
        if !result { no() }
        return result
    }

    func end() {
        log.write(
            .do, name, fields.with(["result": isRefused || isUnderWay ? "refused" : "done", "why": why ?? (isUnderWay ? "an error" : nil)]),
            atMostPerMinute: Self.limitPerMinute, per: name
        )
    }

    // `KeelLog.attempt`, which also makes the act a refused one.

    private func failed(_ what: String, _ error: any Error, _ file: String, _ line: Int) {
        log.failed(what, error, file: file, line: line)
        no("could not \(what)")
    }

    @discardableResult
    func attempt<T>(_ what: String, file: String = #fileID, line: Int = #line, _ work: () throws -> T) -> T? {
        do { return try work() } catch {
            failed(what, error, file, line)
            return nil
        }
    }

    @discardableResult
    func attempt<T>(_ what: String, file: String = #fileID, line: Int = #line, _ work: () throws -> T?) -> T? {
        do { return try work() } catch {
            failed(what, error, file, line)
            return nil
        }
    }

    @discardableResult
    func attempt<T>(_ what: String, file: String = #fileID, line: Int = #line, _ work: () async throws -> T) async -> T? {
        do { return try await work() } catch {
            failed(what, error, file, line)
            return nil
        }
    }

    @discardableResult
    func attempt<T>(_ what: String, file: String = #fileID, line: Int = #line, _ work: () async throws -> T?) async -> T? {
        do { return try await work() } catch {
            failed(what, error, file, line)
            return nil
        }
    }
}
