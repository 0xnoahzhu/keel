import Foundation

/// The English of Keel's own notices as an earlier version stored it, with the words of today (`A201`).
///
/// A notice is kept in English for up to 90 days, and its other language is found by that English. Until 2026-12-27 many of these sentences
/// named IB Gateway; now they say what happened, because TWS answers as well. A sentence that is not in the table stays as it is.
enum WordsOfBefore {
    /// Whole titles, and the beginnings of titles that go on with a time or a number.
    private static let titles: [(former: String, today: String)] = [
        ("IB Gateway connection lost", "Connection lost"),
        // The hour of the restart is chosen by the person: once it was called nightly (`A116`).
        ("IB Gateway nightly restart", "Daily restart"),
        ("IB Gateway daily restart", "Daily restart")
    ]

    /// Sentences that stand in a text, alone or behind others.
    private static let sentences: [(former: String, today: String)] = [
        ("Not connected to IB Gateway. Orders cannot be sent until the connection is back.", BrokerError.defaultNotConnectedMessage),
        ("View only: the Read-Only API is on in IB Gateway. Orders cannot be sent, changed or cancelled.", BrokerError.defaultReadOnlyMessage),
        ("This IB Gateway is signed in to a live account. Keel has closed the connection.", BrokerError.gatewayProblem(.notPaper).description),
        ("IB Gateway did not answer in time.", BrokerError.gatewayProblem(.noAnswer).description),
        ("IB Gateway refused the connection.", BrokerError.gatewayProblem(.refused).description),
        ("IB Gateway ended the connection at once.", BrokerError.gatewayProblem(.endedAtOnce).description),
        ("IB Gateway named no account.", BrokerError.gatewayProblem(.namedNoAccount).description),
        ("IB Gateway has no connection to IBKR\u{2019}s servers.", BrokerError.gatewayProblem(.serversAway).description),
        ("IB Gateway has not sent the positions yet. Nothing was sent.", "The positions have not arrived yet. Nothing was sent."),
        ("IB Gateway has not sent the orders yet. Nothing was sent.", "The orders have not arrived yet. Nothing was sent."),
        ("No IB Gateway is signed in to ", "Nobody is signed in to "),
        (
            "IB Gateway was signed in to another account before IBKR had processed it, so Keel would not hear of a refusal. Before the expiry, look at IBKR whether it stands.",
            "Another account was signed in before IBKR had processed it, so Keel would not hear of a refusal. Before the expiry, look at IBKR whether it stands."
        )
    ]

    static func title(_ text: String) -> String {
        guard let known = titles.first(where: { text.hasPrefix($0.former) }) else { return text }
        return known.today + text.dropFirst(known.former.count)
    }

    static func text(_ text: String) -> String {
        guard text.contains("IB Gateway") else { return text }
        return sentences.reduce(text) { $0.replacingOccurrences(of: $1.former, with: $1.today) }
    }
}
