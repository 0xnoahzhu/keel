import Foundation
import KeelDomain

// MARK: - Whose Words a Notification Has, and Which Text It Was Made From (A108)

extension NotificationItem {
    /// A bulletin of IBKR: its text stays letter for letter. An older Keel marked it only by its id.
    var isBulletin: Bool { brokerWrote == .all || BulletinNotice.isBulletin(self) }

    /// The title is IBKR's as well. A bulletin that came without one has Keel's.
    var hasBrokersTitle: Bool { isBulletin && title != BulletinNotice.title }

    /// The note that the person typed for the alert.
    var typedNote: String? {
        kind == .priceAlert ? facts.first { $0.label == NotificationFact.noteLabel }?.value : nil
    }
}

extension NotificationFact {
    /// The fact that holds the person's own note (`AlertEvaluator`).
    static let noteLabel = "Note"
}

extension EngineText {
    static let fillTitleKeys = ["bought", "sold"].map { "notifications.text.\($0)" }
    static let rejectTitleKeys = ["rejectedFor", "rejected", "exerciseRefused", "lapseRefused"].map { "notifications.text.\($0)" }
    static let systemTitleKeys = [
        "lostFor", "lost", "lostTimes", "serversLostFor", "serversLost", "serversLostTimes", "restarted", "noLine", "files", "belowZero", "bulletin"
    ].map { "notifications.text.\($0)" } + ["about.notice.title"]
    static let systemBodyKeys = [
        "frozenSince", "backSince", "backAgain", "reconnectedAfter", "noLineBody", "belowZeroBody", "closedInOutage"
    ].map { "notifications.text.\($0)" }
    static let filesBodyKeys = ["filesDamaged", "historyDamaged", "filesNewer", "filesUnreadable"].map { "notifications.text.\($0)" }
    static let guidanceKeys = ["retrying", "resend", "riskGuide"].map { "notifications.text.\($0)" } + ["outage.serversComeBack"]
    /// These hold `%@` and are read by their beginning, not by slots.
    static let exerciseTitleKeys = ["exerciseWords", "lapseWords", "exerciseLost", "lapseLost", "exerciseSent", "lapseSent"].map { "notifications.fact.\($0)" }
    static let exerciseBodyKeys = ["exercise.sent.text", "exercise.lost.text", "notifications.fact.exerciseLeft"]
    static let restartTitleKeys: Set<String> = ["notifications.text.restarted", "notifications.fact.sample.restart"]

    /// Every text that a finished English line is read back with, slot by slot. A test holds that each of them can match.
    static var keysReadBySlots: [String] {
        let stored = fillTitleKeys + rejectTitleKeys + systemTitleKeys + systemBodyKeys + filesBodyKeys + guidanceKeys
            + ["notifications.text.lockedBody", "notifications.text.filledOn", "notifications.text.riskOutside", "notifications.text.riskOutsideBody"]
            + ["notifications.fact.sound", "notifications.window"]
        let alerts = AlertKindId.allCases.map { "alerts.text.\($0.rawValue)" } + ["alerts.text.expiryOne"]
            + statusKeys + rearmKeys + valueKeys + momentKeys + alertTitleKeys + alertBodyKeys + systemAlertBodyKeys + missedBodyKeys + missedClauseKeys
        return stored + alerts + factLabelKeys + factValueKeys + riskTitleKeys + riskTextKeys + noteKeys + channelNoteKeys
    }

    /// The text of the catalog that the title of a notice without an order was made from.
    static func titleKey(of item: NotificationItem) -> String? {
        guard item.order == nil, !item.hasBrokersTitle else { return nil }
        if let key = exerciseTitleKeys.first(where: { key in
            item.title.hasPrefix(Localizer.english.string(key).replacingOccurrences(of: "%@", with: ""))
        }) { return key }
        return (systemTitleKeys + rejectTitleKeys + restartTitleKeys.sorted()).first { englishTemplate($0).slots(in: item.title) != nil }
    }

    /// The notice of an outage that is over: its time is the one of the return.
    static func isBackSince(_ item: NotificationItem) -> Bool {
        ["notifications.text.backSince", "notifications.text.backAgain"].contains { englishTemplate($0).slots(in: item.body) != nil }
    }
}

// MARK: - Show in Positions

extension KeelStore {
    /// Portfolio, Positions, with the contract that the notice names: a refused exercise leads to the option it was about.
    func showPosition(namedBy item: NotificationItem) async {
        setDisplayMode(.list, for: .portfolio)
        await navigate(to: .portfolio)
        selectPortfolioTab(.positions)
        let named = optionContract(named: item)
        let held = effectivePositions.first { $0.contract.holdingKey == named?.holdingKey }
            ?? effectivePositions.first { $0.contract.symbol == item.symbol }
        if let held { setSelection(.position(id: held.id)) }
    }
}
