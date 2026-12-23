import Foundation

/// The number IBKR gives an account, as IB Gateway names it when the connection stands: the one key of everything that belongs to an
/// account (`PLAN.md` `A49`, `FEATURE-SPEC.md` 9.8). It never comes from a port, from an address or from the words PAPER and LIVE.
///
/// Who reads or writes orders, positions, fills, figures, notices about orders, alerts on a position, the history of trades or the risk
/// per trade hands one over, and there is no default anywhere: a call that forgets the account does not compile.
public struct AccountNumber: Sendable, Hashable, Codable, CodingKeyRepresentable, Comparable, CustomStringConvertible {
    /// The number as IBKR writes it. For IBKR and for the disk; on screen, and read aloud, stands `masked` (`G04`).
    public let text: String

    public init(_ raw: String) throws(DomainScopeError) {
        text = try AccountMode.validateAccountId(raw)
    }

    /// A number that stands in the code: the invented accounts of the simulated market and of the tests.
    public init(written literal: StaticString) {
        let raw = "\(literal)"
        precondition((try? AccountMode.validateAccountId(raw)) == raw, "Not the number of an account.")
        text = raw
    }

    /// Paper numbers begin with D (`GATEWAY-FACTS.md`, "Account").
    public var mode: AccountMode { AccountMode.inferred(fromAccountId: text) }

    /// `U•••7306`, `DU•••0000`: enough to tell two accounts apart, and nothing that gives one away.
    public var masked: String {
        let letters = text.prefix { $0.isLetter }.uppercased()
        let digits = text.drop { $0.isLetter }
        return "\(letters)\u{2022}\u{2022}\u{2022}\(digits.count > 4 ? String(digits.suffix(4)) : "")"
    }

    /// The words of IBKR with every number of an account in them masked: `DU1234567` and the like stand in some of its messages.
    public static func masked(in words: String) -> String {
        guard words.contains(where: \.isNumber) else { return words }
        return words.replacing(#/\b(?:D?[UFI])\d{5,9}\b/#) { match in (try? AccountNumber(String(match.0)).masked) ?? String(match.0) }
    }

    /// Masked too, so that no message and no test output writes the number out by accident.
    public var description: String { masked }

    public static func < (one: AccountNumber, other: AccountNumber) -> Bool { one.text < other.text }

    // On the disk a number is plain text, also as the key of a dictionary.

    public init(from decoder: any Decoder) throws {
        try self.init(decoder.singleValueContainer().decode(String.self))
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }

    public var codingKey: any CodingKey { NumberKey(stringValue: text) }

    public init?<Key: CodingKey>(codingKey: Key) {
        try? self.init(codingKey.stringValue)
    }

    private struct NumberKey: CodingKey {
        let stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }
}

/// Whom a piece of data belongs to. There is no third answer, and nobody can leave it open.
public enum DataOwner: Sendable, Hashable {
    /// The market, or the person who uses Keel: the same in every account.
    case everyone
    case account(AccountNumber)

    public var account: AccountNumber? {
        if case .account(let number) = self { return number }
        return nil
    }

    /// Whether this stands beside `shown`. What belongs to an account is out of sight while no account is known.
    public func isVisible(in shown: AccountNumber?) -> Bool {
        switch self {
        case .everyone: true
        case .account(let number): number == shown
        }
    }
}

/// An account that Keel can show, and where its IB Gateway is (`KeelBroker.accounts`).
public struct BrokerAccount: Sendable, Hashable, Codable, Identifiable {
    public let number: AccountNumber
    public let host: String
    public let port: Int

    public init(number: AccountNumber, host: String, port: Int) {
        self.number = number
        self.host = host
        self.port = port
    }

    public var id: AccountNumber { number }
    public var isOnThisMac: Bool { ["127.0.0.1", "::1", "localhost"].contains(host) }
}
