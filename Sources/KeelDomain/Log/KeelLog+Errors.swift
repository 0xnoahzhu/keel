import Foundation

/// For the places where an error reaches nobody. They read as they did before:
///
///     let lists = log.attempt("read the lists") { try read(url) }             // was: try? read(url)
///     await log.attempt("save the lists") { try await store.save(lists) }     // was: try? await store.save(lists)
///     guard let contract else { log.missed("a quote without a contract", ["id": id]); return }
///
/// A cancelled task is no error and has no line. An error that says only that nobody was there or nobody answered (`AnswerlessError`) is no
/// fault of Keel: its line is `gateway` `unanswered` (`A99`). The same place has at most ten lines a minute; the others are counted.
extension KeelLog {
    /// Lines a minute from one place in the code.
    public static let limitPerPlace = 10

    @discardableResult
    public func attempt<T>(
        _ what: String, _ fields: @autoclosure () -> LogFields = [:], file: String = #fileID, line: Int = #line,
        _ work: () throws -> T
    ) -> T? {
        do { return try work() } catch {
            failed(what, error, fields(), file: file, line: line)
            return nil
        }
    }

    /// Work whose result can be missing by itself gives one optional, as `try?` does.
    @discardableResult
    public func attempt<T>(
        _ what: String, _ fields: @autoclosure () -> LogFields = [:], file: String = #fileID, line: Int = #line,
        _ work: () throws -> T?
    ) -> T? {
        do { return try work() } catch {
            failed(what, error, fields(), file: file, line: line)
            return nil
        }
    }

    @discardableResult
    public func attempt<T>(
        _ what: String, _ fields: @autoclosure () -> LogFields = [:], file: String = #fileID, line: Int = #line,
        isolation: isolated (any Actor)? = #isolation, _ work: () async throws -> T
    ) async -> T? {
        do { return try await work() } catch {
            failed(what, error, fields(), file: file, line: line)
            return nil
        }
    }

    @discardableResult
    public func attempt<T>(
        _ what: String, _ fields: @autoclosure () -> LogFields = [:], file: String = #fileID, line: Int = #line,
        isolation: isolated (any Actor)? = #isolation, _ work: () async throws -> T?
    ) async -> T? {
        do { return try await work() } catch {
            failed(what, error, fields(), file: file, line: line)
            return nil
        }
    }

    /// An error that somebody caught and nobody is told about.
    public func failed(
        _ what: String, _ error: any Error, _ fields: @autoclosure () -> LogFields = [:],
        file: String = #fileID, line: Int = #line
    ) {
        guard !isSilent, !(error is CancellationError) else { return }
        let isAnswerless = (error as? any AnswerlessError)?.isAnswerless == true
        note(
            isAnswerless ? .gateway : .fault, isAnswerless ? "unanswered" : "error", what,
            (["error": LogFields(error: error)] as LogFields).with(fields()), file: file, line: line
        )
    }

    /// A branch that should not be taken: a `guard … else { return }`, a `default: break`.
    public func missed(
        _ what: String, _ fields: @autoclosure () -> LogFields = [:], file: String = #fileID, line: Int = #line
    ) {
        guard !isSilent else { return }
        note(.fault, "missed", what, fields(), file: file, line: line)
    }

    private func note(_ kind: LogKind, _ event: String, _ what: String, _ fields: LogFields, file: String, line: Int) {
        let place = "\(file):\(line)"
        write(
            kind, event, (["what": what, "at": place] as LogFields).with(fields),
            atMostPerMinute: Self.limitPerPlace, per: place
        )
    }
}

/// An error that can say only that the connection was gone or that a question got no answer. That happens every night and is no fault.
public protocol AnswerlessError: Error {
    var isAnswerless: Bool { get }
}

extension BrokerError: AnswerlessError {
    /// What a question without an answer comes back with.
    public static let noAnswerInTime = BrokerError.gatewayError(code: 0, message: "IB Gateway did not answer in time.")

    public var isAnswerless: Bool {
        switch self {
        case .notConnected, Self.noAnswerInTime, .gatewayError(code: 504, _), .gatewayError(code: 1100, _), .gatewayError(code: 2110, _): true
        case .gatewayProblem(let problem): !problem.isFinal
        default: false
        }
    }
}

extension LogFields {
    /// Type and text of an error; for one of macOS also its domain and its number.
    public init(error: any Error) {
        let type = String(reflecting: Swift.type(of: error))
        if Swift.type(of: error) is NSError.Type || type.hasPrefix("__C.") || type.hasPrefix("Foundation.") {
            let system = error as NSError
            self = ["type": system.domain, "code": system.code, "text": system.localizedDescription]
        } else {
            self = ["type": type, "text": String(describing: error)]
        }
    }
}
